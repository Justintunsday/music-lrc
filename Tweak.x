#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "CaptionClient.h"

static LRCTracks *tracks;
static BOOL localOnly(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.localOnly"];
}
static void event(NSString *message);
static NSUInteger generation;
typedef void (*LRCGetInfo)(dispatch_queue_t,void (^)(NSDictionary *));
static LRCGetInfo getInfo;
static NSString *catalogID;
static NSString *item;
static CFAbsoluteTime parsed;
static NSString *const JTSettingsChangedNotification=@"JTSettingsChanged";

static void refreshTime(void) {
    if (!getInfo) return;
    getInfo(dispatch_get_main_queue(), ^(NSDictionary *info){
        NSString *identifier=[info[@"kMRMediaRemoteNowPlayingInfoUniqueIdentifier"] description] ?: info[@"kMRMediaRemoteNowPlayingInfoTitle"];
        if (identifier && ![item isEqual:identifier]) {
            if (item && CFAbsoluteTimeGetCurrent()-parsed>2) { ++generation; tracks=nil; [CaptionClient.shared cancel]; }
            item=[identifier copy];
            event(@"now playing item changed");
        }
        NSString *song=[info[@"kMRMediaRemoteNowPlayingInfoiTunesStoreIdentifier"] description] ?: [info[@"kMRMediaRemoteNowPlayingInfoStoreIdentifier"] description];
        if (song && ![catalogID isEqual:song]) event([song longLongValue]>0 ? @"catalog ID present" : @"no catalog ID");
        catalogID=song;
    });
}
static void event(NSString *message) {
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:@"MusicLRC.log"];
    @synchronized ([LRCTracks class]) {
        if (![NSFileManager.defaultManager fileExistsAtPath:path] || [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize]>65536)
            [NSData.data writeToFile:path atomically:YES];
        NSFileHandle *h=[NSFileHandle fileHandleForWritingAtPath:path];
        [h seekToEndOfFile];
        [h writeData:[[NSString stringWithFormat:@"%@ %@\n",NSDate.date,message] dataUsingEncoding:NSUTF8StringEncoding]];
        [h closeFile];
    }
}
@interface NSObject (JTMusicModel)
- (NSArray *)lyricsLines;
- (NSArray *)availableTranslations;
- (id)translatedTextForLyricsLine:(id)line language:(NSString *)language;
- (NSString *)translationKey;
- (NSAttributedString *)lyricsText;
- (UILabel *)accessibilityLyricLabel;
- (UILabel *)accessibilitySelectedLyricLabel;
+ (void)fetch:(NSString *)song completion:(void (^)(NSData *,NSString *))completion;
@end

static NSString *normalized(NSString *text) {
    return [[[text ?: @"" lowercaseString] componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
}
static void includeNative(id info,LRCTracks *r) {
    if (![info respondsToSelector:@selector(availableTranslations)] || ![info respondsToSelector:@selector(translatedTextForLyricsLine:language:)]) return;
    NSArray *langs=[info availableTranslations];
    if (![langs isKindOfClass:NSArray.class] || !langs.count || ![langs.firstObject isKindOfClass:NSString.class]) return;
    NSString *lang=[NSBundle preferredLocalizationsFromArray:langs].firstObject ?: langs.firstObject;
    for (id line in [info lyricsLines]) {
        NSString *key=[line translationKey];
        if (!key.length) continue;
        id text=[info translatedTextForLyricsLine:line language:lang];
        if ([text isKindOfClass:NSAttributedString.class]) text=[text string];
        if ([text isKindOfClass:NSString.class] && [text length]) r.translations[key]=text;
    }
}

static void showAlertMessage(UIViewController *presenter, NSString *title, NSString *message) {
    if (!presenter) return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:a animated:YES completion:nil];
}

static void presentLLMConfigAlert(UIViewController *presenter, void (^onSaved)(void)) {
    if (!presenter) return;
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"LLM 翻译设置" message:@"兼容 Chat Completions。保存后自动翻译保持关闭。密钥留空沿用同一地址的已存密钥。" preferredStyle:UIAlertControllerStyleAlert];
    NSArray *fields=@[@"HTTPS 接口地址或 /v1",@"模型名称",@"API 密钥（可选）",@"目标语言"];
    NSArray *values=@[[d stringForKey:@"JTCaption.url"] ?: @"",[d stringForKey:@"JTCaption.model"] ?: @"",@"",[d stringForKey:@"JTCaption.language"] ?: @"简体中文"];
    for (NSInteger i=0;i<4;i++) [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder=fields[i]; f.text=values[i]; f.secureTextEntry=i==2;
        f.autocorrectionType=UITextAutocorrectionTypeNo;
        f.autocapitalizationType=UITextAutocapitalizationTypeNone;
        if (i==0) f.keyboardType=UIKeyboardTypeURL;
    }];
    __weak UIAlertController *weakAlert=a;
    __weak UIViewController *weakPresenter=presenter;
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSArray<UITextField *> *f=weakAlert.textFields;
        NSURL *url=[CaptionClient endpoint:f[0].text];
        NSString *model=[f[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *secret=[CaptionClient normalizedKey:f[2].text];
        NSString *error=nil;
        if (!url || !model.length || !f[3].text.length) error=@"请填写 HTTPS 地址、模型和目标语言。";
        else if (f[2].text.length && !secret.length) error=@"密钥中含空格或非英文字符，请重新粘贴。";
        else if (secret.length && ![CaptionClient.shared saveKey:secret endpoint:url]) error=@"无法写入钥匙串，设置未保存。";
        if (error) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ showAlertMessage(weakPresenter, @"翻译设置", error); });
            return;
        }
        [CaptionClient.shared cancel];
        [d setBool:NO forKey:@"JTCaption.consent"];
        [d setObject:url.absoluteString forKey:@"JTCaption.url"];
        [d setObject:model forKey:@"JTCaption.model"];
        [d setObject:f[3].text forKey:@"JTCaption.language"];
        [NSNotificationCenter.defaultCenter postNotificationName:JTSettingsChangedNotification object:nil];
        if (onSaved) onSaved();
    }]];
    if ([d stringForKey:@"JTCaption.url"].length)
        [a addAction:[UIAlertAction actionWithTitle:@"删除当前密钥并停用" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            [CaptionClient.shared cancel];
            [d setBool:NO forKey:@"JTCaption.consent"];
            [CaptionClient.shared saveKey:@"" endpoint:[CaptionClient endpoint:values[0]]];
            [NSNotificationCenter.defaultCenter postNotificationName:JTSettingsChangedNotification object:nil];
            if (onSaved) onSaved();
        }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:a animated:YES completion:nil];
}

@interface JTSettingsViewController : UITableViewController
@end
@implementation JTSettingsViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"歌词翻译设置";
    self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
}
- (NSArray<NSDictionary *> *)displayRows {
    return @[
        @{@"title":@"显示翻译", @"key":@"JTCaption.translated"},
        @{@"title":@"显示发音", @"key":@"JTCaption.roman"},
        @{@"title":@"隐藏原文", @"key":@"JTCaption.hideSource"},
        @{@"title":@"放大发音", @"key":@"JTCaption.largeReading"}
    ];
}
- (BOOL)isDeepSeekConfigured {
    NSString *raw=[NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.url"] ?: @"";
    return [[NSURL URLWithString:raw].host.lowercaseString isEqual:@"api.deepseek.com"];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section==0) return @"歌词显示";
    if (section==1) return @"LLM 翻译配置";
    return @"本地缓存";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section==1) return localOnly() ? @"本地验证模式已启用，LLM 请求已停用。" : @"开启自动翻译后，仅在打开同步歌词且缺少官方轨道时发送歌词行。";
    return nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section==0) return self.displayRows.count;
    if (section==1) return self.isDeepSeekConfigured ? 3 : 2;
    return 1;
}
- (void)displaySwitchChanged:(UISwitch *)sw {
    NSArray *rows=self.displayRows;
    if (sw.tag<0 || sw.tag>=(NSInteger)rows.count) return;
    NSString *key=rows[sw.tag][@"key"];
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:key];
    event([NSString stringWithFormat:@"settings %@ %d",key,sw.isOn]);
    [NSNotificationCenter.defaultCenter postNotificationName:JTSettingsChangedNotification object:nil];
}
- (void)consentSwitchChanged:(UISwitch *)sw {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    if (!sw.isOn) {
        [CaptionClient.shared cancel];
        [d setBool:NO forKey:@"JTCaption.consent"];
        [NSNotificationCenter.defaultCenter postNotificationName:JTSettingsChangedNotification object:nil];
        return;
    }
    [sw setOn:NO animated:NO];
    if (localOnly()) return;
    NSString *url=[d stringForKey:@"JTCaption.url"];
    if (!url.length) {
        presentLLMConfigAlert(self, ^{ [self.tableView reloadData]; });
        return;
    }
    NSString *msg=[NSString stringWithFormat:@"打开同步歌词时，会将缺少翻译或发音的歌词行发送至 %@，使用 %@ 生成%@翻译和拉丁注音。服务商可能收费。可随时在此关闭。",url,[d stringForKey:@"JTCaption.model"],[d stringForKey:@"JTCaption.language"]];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"开启自动翻译？" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"允许并开启" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [d setBool:YES forKey:@"JTCaption.consent"];
        [d setBool:YES forKey:@"JTCaption.translated"];
        [NSNotificationCenter.defaultCenter postNotificationName:JTSettingsChangedNotification object:nil];
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    if (indexPath.section==0) {
        UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        NSDictionary *item=self.displayRows[indexPath.row];
        cell.textLabel.text=item[@"title"];
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
        UISwitch *sw=[UISwitch new];
        sw.tag=indexPath.row;
        sw.on=[d boolForKey:item[@"key"]];
        [sw addTarget:self action:@selector(displaySwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView=sw;
        return cell;
    }
    if (indexPath.section==1) {
        if (indexPath.row==0) {
            UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text=@"LLM 自动翻译";
            cell.selectionStyle=UITableViewCellSelectionStyleNone;
            UISwitch *sw=[UISwitch new];
            sw.enabled=!localOnly();
            sw.on=!localOnly() && [d boolForKey:@"JTCaption.consent"];
            [sw addTarget:self action:@selector(consentSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView=sw;
            return cell;
        }
        if (indexPath.row==1) {
            UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.textLabel.text=@"接口与密钥设置";
            NSString *model=[d stringForKey:@"JTCaption.model"];
            NSString *lang=[d stringForKey:@"JTCaption.language"] ?: @"简体中文";
            cell.detailTextLabel.text=model.length ? [NSString stringWithFormat:@"%@ · %@",model,lang] : @"未配置";
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text=@"测试连接（不发送歌词）";
        cell.textLabel.textColor=self.view.tintColor;
        return cell;
    }
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text=@"清空本地翻译缓存";
    cell.textLabel.textColor=UIColor.systemRedColor;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section==1 && indexPath.row==1) {
        presentLLMConfigAlert(self, ^{ [self.tableView reloadData]; });
    } else if (indexPath.section==1 && indexPath.row==2) {
        [CaptionClient.shared testDeepSeek:^(NSString *result){
            showAlertMessage(self, @"测试连接", result);
        }];
    } else if (indexPath.section==2 && indexPath.row==0) {
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"清空本地翻译缓存？" message:@"将删除所有已缓存的 LLM 译文和发音。当前显示的内容保留至重新载入歌词。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            BOOL ok=[CaptionClient.shared clearTranslations];
            showAlertMessage(self, @"本地缓存", ok ? @"本地缓存已清空" : @"清空缓存失败");
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
@end

static char sizingKey, baseKey, renderedKey;
static NSAttributedString *sourceLabel(UILabel *label) {
    NSAttributedString *old=objc_getAssociatedObject(label,&renderedKey);
    if (old && [old.string isEqualToString:label.attributedText.string]) return objc_getAssociatedObject(label,&baseKey);
    return label.attributedText;
}
static void configureSizing(UILabel *label,BOOL enabled) {
    NSArray *saved=objc_getAssociatedObject(label,&sizingKey);
    if (enabled) {
        if (!saved) objc_setAssociatedObject(label,&sizingKey,@[@(label.adjustsFontSizeToFitWidth),@(label.numberOfLines),@(label.lineBreakMode)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (label.adjustsFontSizeToFitWidth) label.adjustsFontSizeToFitWidth=NO;
        if (label.numberOfLines) label.numberOfLines=0;
        if (label.lineBreakMode!=NSLineBreakByWordWrapping) label.lineBreakMode=NSLineBreakByWordWrapping;
    } else if (saved) {
        label.adjustsFontSizeToFitWidth=[saved[0] boolValue];
        label.numberOfLines=[saved[1] integerValue];
        label.lineBreakMode=[saved[2] integerValue];
        objc_setAssociatedObject(label,&sizingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static BOOL renderLabel(UILabel *label,UILabel *reference,NSString *translation,NSString *reading,BOOL hide,BOOL large) {
    if (![label isKindOfClass:UILabel.class]) return NO;
    NSAttributedString *base=sourceLabel(label);
    if (!base.length) return NO;
    BOOL active=translation.length || reading.length;
    if (!active && !objc_getAssociatedObject(label,&baseKey)) return NO;
    // Reused selected labels inherit the previous first run (the smaller reading).
    // Restore only the source font, keeping the selected foreground and emphasis.
    NSAttributedString *original=reference ? sourceLabel(reference) : nil;
    if (original.length && [original.string isEqual:base.string]) {
        UIFont *font=[original attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: reference.font;
        UIFont *current=[base attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: label.font;
        if (font && current.pointSize<font.pointSize-1) {
            NSMutableAttributedString *fixed=[base mutableCopy];
            [fixed addAttribute:NSFontAttributeName value:font range:NSMakeRange(0,fixed.length)];
            base=fixed;
        }
    }
    configureSizing(label,active);
    NSMutableAttributedString *out=[NSMutableAttributedString new];
    void (^append)(NSString *,BOOL)=^(NSString *text,BOOL big) {
        if (!text.length) return;
        NSMutableDictionary *attrs=[[base attributesAtIndex:0 effectiveRange:NULL] mutableCopy];
        UIFont *font=attrs[NSFontAttributeName] ?: label.font;
        attrs[NSFontAttributeName]=[UIFont systemFontOfSize:big ? font.pointSize : MAX(14,round(font.pointSize*0.60)) weight:big ? UIFontWeightBold : UIFontWeightSemibold];
        NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
        style.alignment=label.textAlignment;
        style.paragraphSpacingBefore=3; style.paragraphSpacing=3;
        attrs[NSParagraphStyleAttributeName]=style;
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:out.length ? [@"\n" stringByAppendingString:text] : text attributes:attrs]];
    };
    append(reading,large || hide);
    if (!hide || !active) {
        if (out.length) [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:[base attributesAtIndex:0 effectiveRange:NULL]]];
        [out appendAttributedString:base];
    }
    append(translation,hide && !reading.length);
    if ([out.string isEqualToString:label.text] && [out isEqualToAttributedString:label.attributedText]) return NO;
    objc_setAssociatedObject(label,&baseKey,active ? base : nil,OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(label,&renderedKey,active ? out : nil,OBJC_ASSOCIATION_COPY_NONATOMIC);
    label.attributedText=out;
    [label invalidateIntrinsicContentSize];
    return YES;
}

@interface LRCPanel : UIButton
@property(nonatomic,copy) NSString *status;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,weak) LRCTracks *attempted;
@property(nonatomic,copy) NSDictionary *keyByText;
@property(nonatomic,strong) LRCTracks *model;
@property(nonatomic) BOOL translated, roman, hideSource, largeReading;
@end
@implementation LRCPanel
- (BOOL)hasReading { return _model.readings.count && _roman; }
- (BOOL)hasTranslation { return _model.translations.count && _translated; }
- (UIAction *)option:(NSString *)title symbol:(NSString *)symbol key:(NSString *)key allowed:(BOOL)allowed {
    __weak LRCPanel *weakSelf=self;
    UIAction *a=[UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(UIAction *action) {
        LRCPanel *panel=weakSelf;
        BOOL value=![[panel valueForKey:key] boolValue];
        [panel setValue:@(value) forKey:key];
        [NSUserDefaults.standardUserDefaults setBool:value forKey:[@"JTCaption." stringByAppendingString:key]];
        event([NSString stringWithFormat:@"toggle %@ %d",key,value]);
        [panel configure];
    }];
    a.state=allowed && [[self valueForKey:key] boolValue] ? UIMenuElementStateOn : UIMenuElementStateOff;
    if (!allowed) a.attributes=UIMenuElementAttributesDisabled;
    return a;
}
- (UIViewController *)presenter {
    UIViewController *vc=self.window.rootViewController;
    while (vc.presentedViewController) vc=vc.presentedViewController;
    return vc;
}
- (void)generate {
    LRCTracks *current=_model;
    if (!current || !self.window) return;
    if ([CaptionClient.shared restoreCached:current]) {
        self.status=@"已读取本地译文";
        if (![NSUserDefaults.standardUserDefaults objectForKey:@"JTCaption.translated"]) self.translated=YES;
        [self configure];
        return;
    }
    if (localOnly() || ![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"]) return;
    __weak LRCPanel *weakSelf=self;
    [CaptionClient.shared generate:current completion:^(NSString *status){
        LRCPanel *panel=weakSelf;
        if (!panel || current!=tracks) return;
        panel.status=status;
        [panel configure];
    }];
}
- (UIMenu *)quickActionMenu {
    if (localOnly()) {
        UIAction *note=[UIAction actionWithTitle:@"本地验证 · LLM 已停用" image:nil identifier:nil handler:^(UIAction *a){}];
        note.attributes=UIMenuElementAttributesDisabled;
        return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[note]];
    }
    __weak LRCPanel *w=self;
    BOOL on=[NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"];
    NSMutableArray *options=[NSMutableArray array];
    if (!on && [NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.url"].length && self.model.lines.count) {
        UIAction *once=[UIAction actionWithTitle:@"仅翻译这首歌" image:[UIImage systemImageNamed:@"music.note"] identifier:nil handler:^(UIAction *a){
            LRCPanel *p=w;
            LRCTracks *snapshot=p.model;
            NSString *host=[NSURL URLWithString:[NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.url"]].host;
            UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"仅翻译这首歌？" message:[NSString stringWithFormat:@"本曲歌词将发送至 %@，可能产生费用。译文和发音将缓存在本机。不会开启自动翻译。",host] preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"翻译" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){
                if (!snapshot || snapshot!=tracks || snapshot!=p.model) return;
                p.translated=YES;
                [CaptionClient.shared translateOnce:snapshot completion:^(NSString *result){
                    if (snapshot!=tracks) return;
                    p.status=result; [p configure];
                }];
            }]];
            [[p presenter] presentViewController:alert animated:YES completion:nil];
        }];
        [options addObject:once];
    }
    if (on) {
        UIAction *retry=[UIAction actionWithTitle:self.status ?: @"重新请求" image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a){ [w generate]; }];
        [options addObject:retry];
    } else if (self.status) {
        UIAction *progress=[UIAction actionWithTitle:self.status image:nil identifier:nil handler:^(UIAction *a){}];
        progress.attributes=UIMenuElementAttributesDisabled;
        [options addObject:progress];
    }
    UIAction *hint=[UIAction actionWithTitle:@"更多设置请在「账户」中调整" image:[UIImage systemImageNamed:@"person.crop.circle"] identifier:nil handler:^(UIAction *a){}];
    hint.attributes=UIMenuElementAttributesDisabled;
    [options addObject:hint];
    return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:options];
}
- (void)configure {
    BOOL show=self.hasTranslation || self.hasReading;
    self.menu=[UIMenu menuWithTitle:@"翻译和发音" children:@[
        [self option:@"显示翻译" symbol:@"character.bubble" key:@"translated" allowed:_model.translations.count>0],
        [self option:@"显示发音" symbol:@"waveform" key:@"roman" allowed:_model.readings.count>0],
        [self option:@"隐藏原文" symbol:@"eye.slash" key:@"hideSource" allowed:show],
        [self option:@"放大发音" symbol:@"textformat.size" key:@"largeReading" allowed:self.hasReading],
        [self quickActionMenu]]];
    self.backgroundColor=[UIColor colorWithWhite:1 alpha:show ? 0.94 : 0.19];
    self.tintColor=show ? UIColor.blackColor : UIColor.whiteColor;
    self.accessibilityValue=show ? @"已开启" : @"未开启";
    [self applyNative];
}
- (void)applyNative {
    UIView *host=self.superview;
    if (!host) return;
    NSMutableDictionary *index=[NSMutableDictionary dictionary];
    for (NSDictionary *line in _model.lines) {
        NSString *norm=normalized(line[@"text"]);
        if (!index[norm]) index[norm]=[NSMutableArray array];
        [index[norm] addObject:line[@"key"]];
    }
    NSMutableDictionary *lookup=[NSMutableDictionary dictionary];
    for (NSString *text in index) lookup[text]=[index[text] firstObject];
    _keyByText=lookup;
    NSInteger count=0,matched=0,changed=0;
    for (UIView *scroll in host.subviews) {
        if (![scroll isKindOfClass:UIScrollView.class]) continue;
        NSArray *rows=[scroll.subviews sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            return [@(a.center.y) compare:@(b.center.y)];
        }];
        for (UIView *row in rows) {
            if (![NSStringFromClass(row.class) hasSuffix:@".SyncedLyricsLineView"] || ![row respondsToSelector:@selector(accessibilityLyricLabel)]) continue;
            UILabel *label=[row accessibilityLyricLabel];
            if (![label isKindOfClass:UILabel.class]) continue;
            count++;
            NSMutableArray *keys=index[normalized(sourceLabel(label).string)];
            NSString *key=keys.firstObject;
            if (key) { matched++; [keys removeObjectAtIndex:0]; }
            NSString *t=key && self.hasTranslation ? _model.translations[key] : nil;
            NSString *r=key && self.hasReading ? _model.readings[key] : nil;

            BOOL updated=renderLabel(label,nil,t,r,_hideSource,_largeReading);
            if ([row respondsToSelector:@selector(accessibilitySelectedLyricLabel)]) {
                UILabel *selected=[row accessibilitySelectedLyricLabel];
                if (selected!=label && [selected isKindOfClass:UILabel.class] && [normalized(sourceLabel(selected).string) isEqual:normalized(sourceLabel(label).string)])
                    updated|=renderLabel(selected,label,t,r,_hideSource,_largeReading);
            }
            if (updated) { [row setNeedsLayout]; changed++; }
        }
    }
    if (changed && host.window && host.bounds.size.width>1) {
        [UIView performWithoutAnimation:^{
            CGRect bounds=host.bounds;
            CGRect resized=bounds;
            resized.size.width+=1.0/host.window.screen.scale;
            host.bounds=resized;
            [host setNeedsLayout]; [host layoutIfNeeded];
            host.bounds=bounds;
            [host setNeedsLayout]; [host layoutIfNeeded];
        }];
    }
    event([NSString stringWithFormat:@"native rows=%ld matched=%ld updated=%ld",(long)count,(long)matched,(long)changed]);
}
- (void)catalog {
    LRCTracks *current=_model;
    if (!current || _attempted==current || !catalogID.length || [catalogID isEqual:@"0"]) return;
    Class c=NSClassFromString(@"JTCatalog");
    if (![c respondsToSelector:@selector(fetch:completion:)]) return;
    _attempted=current;
    NSString *requested=catalogID;
    [c fetch:requested completion:^(NSData *data,NSString *status){
        if (current!=tracks || ![catalogID isEqual:requested]) return;
        event(status);
        if (!data) return;
        LRCTracks *extra=[[LRCTracks alloc] initWithData:data];
        NSUInteger merged=[current mergeSupplement:extra];
        event([NSString stringWithFormat:@"catalog matched=%lu",(unsigned long)merged]);
        if (merged) [self configure];
    }];
}
- (void)update {
    if (_model!=tracks) { _model=tracks; _status=nil; [self configure]; [self generate]; }
    [self catalog];
}
- (void)bindRow:(UIView *)row {
    if ((!self.hasTranslation && !self.hasReading) || _model!=tracks) return;
    UILabel *label=[row accessibilityLyricLabel];
    if (![label isKindOfClass:UILabel.class] || !label.text.length) return;
    NSAttributedString *display=objc_getAssociatedObject(label,&renderedKey);
    UILabel *selected=[row respondsToSelector:@selector(accessibilitySelectedLyricLabel)] ? [row accessibilitySelectedLyricLabel] : nil;
    BOOL hasSelected=selected && selected!=label && [selected isKindOfClass:UILabel.class];
    NSAttributedString *selDisplay=hasSelected ? objc_getAssociatedObject(selected,&renderedKey) : nil;
    BOOL labelReady=display && [display.string isEqualToString:label.text];
    BOOL selectedReady=!hasSelected || !selected.text.length || (selDisplay && [selDisplay.string isEqualToString:selected.text] && (!display || [selected.text isEqualToString:display.string]));
    if (labelReady && selectedReady) return;
    NSString *text=normalized(sourceLabel(label).string);
    NSString *key=_keyByText[text];
    if (!key) return;
    NSString *t=self.hasTranslation ? _model.translations[key] : nil;
    NSString *r=self.hasReading ? _model.readings[key] : nil;
    if (t.length || r.length) {
        if (!labelReady) renderLabel(label,nil,t,r,_hideSource,_largeReading);
        if (hasSelected && selected.text.length && !selectedReady) {
            NSString *selNorm=normalized(sourceLabel(selected).string);
            if ([selNorm isEqualToString:text]) {
                renderLabel(selected,label,t,r,_hideSource,_largeReading);
                event(@"selected text bound");
            }
        }
    }
}
- (void)reloadPrefs {
    for (NSString *key in @[@"translated",@"roman",@"hideSource",@"largeReading"]) {
        [self setValue:@([NSUserDefaults.standardUserDefaults boolForKey:[@"JTCaption." stringByAppendingString:key]]) forKey:key];
    }
}
- (void)settingsChanged:(NSNotification *)n {
    [self reloadPrefs];
    self.status=nil;
    [self configure];
    [self generate];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_timer invalidate]; _timer=nil;
    if (self.window) {
        __weak LRCPanel *weakSelf=self;
        _timer=[NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t){ refreshTime(); [weakSelf update]; }];
    }
}
- (void)nativeUpdate:(NSNotification *)n { if (n.object==_model) [self configure]; }
- (void)attach:(UIView *)v {
    self.translatesAutoresizingMaskIntoConstraints=NO;
    self.layer.cornerRadius=21;
    self.showsMenuAsPrimaryAction=YES;
    self.accessibilityLabel=@"翻译和发音";
    [self setImage:[UIImage systemImageNamed:@"character.bubble.fill"] forState:0];
    [v addSubview:self];
    [NSLayoutConstraint activateConstraints:@[
        [self.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-23],
        [self.widthAnchor constraintEqualToConstant:42],
        [self.heightAnchor constraintEqualToConstant:42],
        [self.bottomAnchor constraintEqualToAnchor:v.safeAreaLayoutGuide.bottomAnchor constant:-55]]];
    [self reloadPrefs];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(nativeUpdate:) name:@"JTNativeUpdated" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsChanged:) name:JTSettingsChangedNotification object:nil];
    _model=tracks;
    [self configure]; [self generate];
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end

static void bindNativeRow(UIView *row) {
    UIView *host=row.superview.superview;
    if (!host || !tracks || ![row respondsToSelector:@selector(accessibilityLyricLabel)]) return;
    for (UIView *v in host.subviews) if (v.tag==786318 && [v isKindOfClass:LRCPanel.class]) {
        [(LRCPanel *)v bindRow:row]; return;
    }
}
static CGFloat requiredHeight(UILabel *label, CGFloat width) {
    if (!label || width<1 || !objc_getAssociatedObject(label,&renderedKey)) return 0;
    return ceil([label sizeThatFits:CGSizeMake(width,CGFLOAT_MAX)].height);
}
static void fitNativeLabel(UIView *row) {
    if (![row respondsToSelector:@selector(accessibilityLyricLabel)]) return;
    UILabel *l=[row accessibilityLyricLabel];
    if (![l isKindOfClass:UILabel.class] || !objc_getAssociatedObject(l,&renderedKey)) return;
    UILabel *active=[row respondsToSelector:@selector(accessibilitySelectedLyricLabel)] ? [row accessibilitySelectedLyricLabel] : nil;
    for (UILabel *target in active && active!=l && [active isKindOfClass:UILabel.class] ? @[l,active] : @[l]) {
        CGFloat h=requiredHeight(target,target.bounds.size.width);
        if (h<=target.bounds.size.height+0.5) continue;
        CGRect frame=target.frame;
        frame.size.height=h;
        target.frame=frame;
    }
}

%group NativeController
%hook JTNativeController
- (void)displayLinkFired:(CADisplayLink *)link {
    %orig;
    if (!tracks || (!tracks.translations.count && !tracks.readings.count)) return;
    UIView *host=[(UIViewController *)self viewIfLoaded];
    if (!host) return;
    LRCPanel *panel=nil;
    for (UIView *v in host.subviews) {
        if (v.tag==786318 && [v isKindOfClass:LRCPanel.class]) { panel=(LRCPanel *)v; break; }
    }
    if (!panel || (!panel.hasTranslation && !panel.hasReading)) return;
    for (UIView *scroll in host.subviews) {
        if (![scroll isKindOfClass:UIScrollView.class]) continue;
        for (UIView *row in scroll.subviews) {
            if (![row respondsToSelector:@selector(accessibilitySelectedLyricLabel)]) continue;
            UILabel *active=[row accessibilitySelectedLyricLabel];
            if (!active || ![active isKindOfClass:UILabel.class]) continue;
            UILabel *normal=[row accessibilityLyricLabel];
            if (!normal || active==normal) continue;
            NSAttributedString *target=objc_getAssociatedObject(normal,&renderedKey);
            if (!target) continue;
            if (![active.text isEqualToString:target.string]) {
                [panel bindRow:row];
            }
            CGFloat needed=MAX(normal.bounds.size.height, requiredHeight(active, active.bounds.size.width));
            if (active.bounds.size.height+0.5<needed) {
                CGRect f=active.frame;
                f.size.height=needed;
                active.frame=f;
            }
        }
    }
}
%end
%end

%group NativeRows
%hook JTNativeRow
- (CGSize)sizeThatFits:(CGSize)size {
    bindNativeRow((UIView *)self);
    CGSize result=%orig;
    UILabel *l=[(UIView *)self accessibilityLyricLabel];
    if ([l isKindOfClass:UILabel.class]) {
        CGFloat w=l.bounds.size.width>1 ? l.bounds.size.width : size.width;
        if (objc_getAssociatedObject(l,&renderedKey)) result.height=MAX(result.height,requiredHeight(l,w)+10);
    }
    return result;
}
- (void)layoutSubviews {
    bindNativeRow((UIView *)self);
    %orig;
    bindNativeRow((UIView *)self);
    fitNativeLabel((UIView *)self);
}
%end
%end

%hook UILabel
- (void)setFont:(UIFont *)font {
    NSAttributedString *rendered=objc_getAssociatedObject(self,&renderedKey);
    if (rendered && [rendered.string isEqual:self.text]) return;
    %orig(font);
}
- (void)setAttributedText:(NSAttributedString *)text {
    NSAttributedString *rendered=objc_getAssociatedObject(self,&renderedKey);
    if (rendered) {
        NSAttributedString *base=objc_getAssociatedObject(self,&baseKey);
        if ([text.string isEqualToString:base.string] || [text.string isEqualToString:rendered.string]) {
            text=rendered;
        } else if (text.length && ![text.string isEqualToString:rendered.string]) {
            configureSizing(self,NO);
            objc_setAssociatedObject(self,&baseKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self,&renderedKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    %orig(text);
}
- (void)setText:(NSString *)text {
    NSAttributedString *rendered=objc_getAssociatedObject(self,&renderedKey);
    if (rendered && text.length) {
        NSAttributedString *base=objc_getAssociatedObject(self,&baseKey);
        if ([text isEqualToString:base.string] || [text isEqualToString:rendered.string]) {
            if (![self.attributedText.string isEqual:rendered.string]) self.attributedText=rendered;
            return;
        }
        configureSizing(self,NO);
        objc_setAssociatedObject(self,&baseKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self,&renderedKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig(text);
}
%end

%group XML
%hook MSVLyricsTTMLParser
- (id)initWithTTMLData:(NSData *)data {
    id result=%orig;
    if (result && [data isKindOfClass:NSData.class]) {
        NSData *copy=[data copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            parsed=CFAbsoluteTimeGetCurrent(); NSUInteger rev=++generation;
            tracks=nil; [CaptionClient.shared cancel];
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                LRCTracks *r=[[LRCTracks alloc] initWithData:copy];
                event([NSString stringWithFormat:@"lines=%lu translations=%lu readings=%lu",(unsigned long)r.lines.count,(unsigned long)r.translations.count,(unsigned long)r.readings.count]);
                dispatch_async(dispatch_get_main_queue(), ^{ if (generation==rev) {
                    tracks=r;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
                        if (tracks!=r || ![result respondsToSelector:NSSelectorFromString(@"lyricsInfo")]) return;
                        NSUInteger before=r.translations.count;
                        includeNative([result valueForKey:@"lyricsInfo"],r);
                        if (r.translations.count!=before) [NSNotificationCenter.defaultCenter postNotificationName:@"JTNativeUpdated" object:r];
                    });
                } });
            });
        });
    }
    return result;
}
%end
%end

static void attachAccountSettingsButton(UIViewController *vc) {
    UINavigationController *nav=vc.navigationController;
    UIViewController *target=nav.topViewController ?: vc;
    if (!target || target.navigationItem.leftBarButtonItem.tag==786319 || target.navigationItem.leftBarButtonItem) return;
    __weak UINavigationController *weakNav=nav;
    __weak UIViewController *weakTarget=target;
    UIAction *open=[UIAction actionWithTitle:@"歌词翻译" image:nil identifier:nil handler:^(UIAction *action) {
        JTSettingsViewController *settings=[[JTSettingsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
        if (weakNav) {
            [weakNav pushViewController:settings animated:YES];
        } else if (weakTarget) {
            UINavigationController *sheet=[[UINavigationController alloc] initWithRootViewController:settings];
            settings.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone primaryAction:[UIAction actionWithHandler:^(UIAction *a){ [sheet dismissViewControllerAnimated:YES completion:nil]; }]];
            [weakTarget presentViewController:sheet animated:YES completion:nil];
        }
    }];
    UIBarButtonItem *btn=[[UIBarButtonItem alloc] initWithPrimaryAction:open];
    btn.title=@"歌词翻译";
    btn.tag=786319;
    target.navigationItem.leftBarButtonItem=btn;
    event([@"account settings button attached " stringByAppendingString:NSStringFromClass(vc.class)]);
}

%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    NSString *name=NSStringFromClass(self.class);
    if ([name hasSuffix:@"JSSettingsViewController"] || [name hasSuffix:@"JSSettingsContainerViewController"]) {
        attachAccountSettingsButton(self);
        return;
    }
    if (![name hasSuffix:@"SyncedLyricsViewController"]) return;
    UIView *v=self.view;
    if ([v viewWithTag:786318]) return;
    LRCPanel *panel=[LRCPanel new]; panel.tag=786318; [panel attach:v];
    event([@"panel " stringByAppendingString:name]);
}
%end

%ctor {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.Music"]) return;
        NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
        if (localOnly()) {
            [prefs setBool:NO forKey:@"JTCaption.consent"];
            event(@"local verification: LLM disabled");
        }
        if (![prefs boolForKey:@"JTCaption.nativeRows1"]) {
            [prefs setBool:NO forKey:@"JTCaption.consent"];
            [prefs setBool:YES forKey:@"JTCaption.nativeRows1"];
        }
        %init;
        Class controller=NSClassFromString(@"MusicApplication.SyncedLyricsViewController");
        if (controller && [controller instancesRespondToSelector:NSSelectorFromString(@"displayLinkFired:")]) {
            %init(NativeController, JTNativeController=controller);
            event(@"native display link enabled");
        }
        Class row=NSClassFromString(@"MusicApplication.SyncedLyricsLineView");
        if (row && [row instancesRespondToSelector:@selector(accessibilityLyricLabel)]) {
            %init(NativeRows, JTNativeRow=row);
            event(@"native row binding enabled");
        }
        Class c=NSClassFromString(@"MSVLyricsTTMLParser");
        if (class_getInstanceMethod(c,NSSelectorFromString(@"initWithTTMLData:"))) {
            %init(XML);
            event(@"loaded parser enabled");
        } else event(@"parser unavailable");
        getInfo=(LRCGetInfo)dlsym(RTLD_DEFAULT,"MRMediaRemoteGetNowPlayingInfo");
        event(getInfo ? @"async clock enabled" : @"clock missing");
    }
}
