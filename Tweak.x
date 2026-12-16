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
static NSString *nowTitle;
static NSString *nowArtist;
static NSString *item;
static CFAbsoluteTime parsed;
static NSString *const JTSettingsChangedNotification=@"JTSettingsChanged";

static void attachCatalogMetadata(LRCTracks *r, BOOL forceOverwrite) {
    if (!r || r!=tracks) return;
    if ([catalogID longLongValue]>0) {
        if (forceOverwrite || !r.title.length) r.title=nowTitle;
        if (forceOverwrite || !r.artist.length) r.artist=nowArtist;
    } else if (forceOverwrite) {
        r.title=nil;
        r.artist=nil;
    }
}

static void refreshTime(void) {
    if (!getInfo) return;
    getInfo(dispatch_get_main_queue(), ^(NSDictionary *info){
        NSString *identifier=[info[@"kMRMediaRemoteNowPlayingInfoUniqueIdentifier"] description] ?: info[@"kMRMediaRemoteNowPlayingInfoTitle"];
        BOOL itemChanged=NO;
        if (identifier && ![item isEqual:identifier]) {
            if (item && CFAbsoluteTimeGetCurrent()-parsed>2) { ++generation; tracks=nil; [CaptionClient.shared cancel]; }
            item=[identifier copy];
            nowTitle=nil;
            nowArtist=nil;
            itemChanged=YES;
            event(@"now playing item changed");
        }
        NSString *song=[info[@"kMRMediaRemoteNowPlayingInfoiTunesStoreIdentifier"] description] ?: [info[@"kMRMediaRemoteNowPlayingInfoStoreIdentifier"] description];
        if (song && ![catalogID isEqual:song]) event([song longLongValue]>0 ? @"catalog ID present" : @"no catalog ID");
        catalogID=song;
        if ([song longLongValue]>0) {
            NSString *t=info[@"kMRMediaRemoteNowPlayingInfoTitle"];
            NSString *a=info[@"kMRMediaRemoteNowPlayingInfoArtist"];
            nowTitle=[t isKindOfClass:NSString.class] && t.length ? [t copy] : nil;
            nowArtist=[a isKindOfClass:NSString.class] && a.length ? [a copy] : nil;
            attachCatalogMetadata(tracks, itemChanged);
        } else {
            nowTitle=nil;
            nowArtist=nil;
            if (itemChanged) attachCatalogMetadata(tracks, YES);
        }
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
    if (!text.length) return @"";
    NSMutableString *s=[text.lowercaseString mutableCopy];
    [s replaceOccurrencesOfString:@"\u2019" withString:@"'" options:0 range:NSMakeRange(0,s.length)];
    [s replaceOccurrencesOfString:@"\u2018" withString:@"'" options:0 range:NSMakeRange(0,s.length)];
    [s replaceOccurrencesOfString:@"\u201C" withString:@"\"" options:0 range:NSMakeRange(0,s.length)];
    [s replaceOccurrencesOfString:@"\u201D" withString:@"\"" options:0 range:NSMakeRange(0,s.length)];
    [s replaceOccurrencesOfString:@"\u00A0" withString:@" " options:0 range:NSMakeRange(0,s.length)];
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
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
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshTable) name:@"JTCaptionStatusNotification" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshTable) name:@"JTNativeUpdated" object:nil];
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (void)refreshTable {
    if (self.isViewLoaded && self.view.window) [self.tableView reloadData];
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
- (BOOL)hasEndpointConfigured {
    NSString *raw=[NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.url"] ?: @"";
    NSString *model=[NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.model"] ?: @"";
    return [CaptionClient endpoint:raw]!=nil && model.length>0;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section==0) return @"歌词显示";
    if (section==1) return @"当前歌曲";
    if (section==2) return @"LLM 翻译配置";
    return @"本地缓存";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section==1) {
        if (!tracks.lines.count) return @"播放并加载同步歌词后，可在此手动翻译或精校当前曲目。";
        NSString *status=CaptionClient.shared.lastStatus;
        NSString *summary=[NSString stringWithFormat:@"已加载 %lu 行歌词 · 已译 %lu 行",(unsigned long)tracks.lines.count,(unsigned long)tracks.translations.count];
        return status.length ? [NSString stringWithFormat:@"%@ · %@",summary,status] : summary;
    }
    if (section==2) return localOnly() ? @"本地验证模式已启用，LLM 请求已停用。" : @"开启自动翻译后，仅在打开同步歌词且缺少官方轨道时发送歌词行。";
    return nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section==0) return self.displayRows.count;
    if (section==1) return 1;
    if (section==2) return self.isDeepSeekConfigured ? 3 : 2;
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
- (void)translateCurrentSong:(BOOL)force {
    LRCTracks *snapshot=tracks;
    if (!snapshot.lines.count || localOnly() || !self.hasEndpointConfigured) return;
    attachCatalogMetadata(snapshot, NO);
    NSURL *url=[CaptionClient endpoint:[NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.url"] ?: @""];
    NSString *host=url.host ?: @"接口";
    NSString *title=force ? @"重新翻译当前歌曲？" : @"仅翻译当前歌曲？";
    NSString *msg=[NSString stringWithFormat:@"本曲歌词将发送至 %@ 进行翻译与精校润色，可能产生费用。不会开启全局自动翻译。",host];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak JTSettingsViewController *weakSelf=self;
    [alert addAction:[UIAlertAction actionWithTitle:force ? @"重新翻译" : @"翻译" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){
        if (!snapshot || snapshot!=tracks) return;
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"JTCaption.translated"];
        [CaptionClient.shared translateOnce:snapshot force:force completion:^(NSString *result){
            if (snapshot!=tracks) return;
            [NSNotificationCenter.defaultCenter postNotificationName:@"JTNativeUpdated" object:snapshot];
            [weakSelf refreshTable];
        }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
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
        UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        BOOL hasTracks=tracks.lines.count>0 && !localOnly() && self.hasEndpointConfigured;
        BOOL hasTr=tracks.translations.count>0;
        cell.textLabel.text=hasTr ? @"重新翻译当前歌曲" : @"翻译当前歌曲";
        cell.textLabel.textColor=hasTracks ? self.view.tintColor : UIColor.secondaryLabelColor;
        cell.detailTextLabel.text=tracks.title.length ? tracks.title : (tracks.lines.count ? @"已加载歌词" : @"无歌词");
        cell.selectionStyle=hasTracks ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (indexPath.section==2) {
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
    if (indexPath.section==1 && indexPath.row==0) {
        if (tracks.lines.count && !localOnly() && self.hasEndpointConfigured) {
            [self translateCurrentSong:tracks.translations.count>0];
        }
    } else if (indexPath.section==2 && indexPath.row==1) {
        presentLLMConfigAlert(self, ^{ [self.tableView reloadData]; });
    } else if (indexPath.section==2 && indexPath.row==2) {
        [CaptionClient.shared testDeepSeek:^(NSString *result){
            showAlertMessage(self, @"测试连接", result);
        }];
    } else if (indexPath.section==3 && indexPath.row==0) {
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"清空本地翻译缓存？" message:@"将删除所有已缓存的 LLM 译文和发音。当前显示的内容保留至重新载入歌词。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            BOOL ok=[CaptionClient.shared clearTranslations];
            [self refreshTable];
            showAlertMessage(self, @"本地缓存", ok ? @"本地缓存已清空" : @"清空缓存失败");
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
@end

static char sizingKey, baseKey, renderedKey, rowLineKey, rowTextKey;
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

@interface JTLyricsBindingView : UIView
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,weak) LRCTracks *attempted;
@property(nonatomic,copy) NSDictionary *keysByText;
@property(nonatomic,strong) LRCTracks *model;
@property(nonatomic) BOOL translated, roman, hideSource, largeReading;
@end
@implementation JTLyricsBindingView
- (BOOL)hasReading { return _model.readings.count && _roman; }
- (BOOL)hasTranslation { return _model.translations.count && _translated; }
- (void)generate {
    LRCTracks *current=_model;
    if (!current || !self.window) return;
    if ([CaptionClient.shared restoreCached:current]) {
        if (![NSUserDefaults.standardUserDefaults objectForKey:@"JTCaption.translated"]) self.translated=YES;
        [self applyNative];
        return;
    }
    if (localOnly() || ![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"]) return;
    __weak JTLyricsBindingView *weakSelf=self;
    double delay=MAX(0.0, 0.40-(CFAbsoluteTimeGetCurrent()-parsed));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        JTLyricsBindingView *panel=weakSelf;
        if (!panel || !panel.window || current!=tracks || panel.model!=current) return;
        if (![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"]) return;
        attachCatalogMetadata(current, NO);
        [CaptionClient.shared generate:current completion:^(NSString *status){
            JTLyricsBindingView *p=weakSelf;
            if (!p || current!=tracks) return;
            [p applyNative];
        }];
    });
}
- (void)applyNative {
    UIView *host=self.superview;
    if (!host) return;
    NSMutableDictionary *index=[NSMutableDictionary dictionary];
    NSMutableDictionary *allKeys=[NSMutableDictionary dictionary];
    for (NSDictionary *line in _model.lines) {
        NSString *norm=normalized(line[@"text"]);
        if (!index[norm]) {
            index[norm]=[NSMutableArray array];
            allKeys[norm]=[NSMutableArray array];
        }
        [index[norm] addObject:line[@"key"]];
        [allKeys[norm] addObject:line[@"key"]];
    }
    _keysByText=allKeys;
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
            NSString *norm=normalized(sourceLabel(label).string);
            NSMutableArray *keys=index[norm];
            NSString *key=keys.firstObject;
            if (key) {
                matched++;
                [keys removeObjectAtIndex:0];
                objc_setAssociatedObject(row,&rowLineKey,key,OBJC_ASSOCIATION_COPY_NONATOMIC);
                objc_setAssociatedObject(row,&rowTextKey,norm,OBJC_ASSOCIATION_COPY_NONATOMIC);
            } else {
                objc_setAssociatedObject(row,&rowLineKey,nil,OBJC_ASSOCIATION_COPY_NONATOMIC);
                objc_setAssociatedObject(row,&rowTextKey,nil,OBJC_ASSOCIATION_COPY_NONATOMIC);
            }
            NSString *t=key && self.hasTranslation ? _model.translations[key] : nil;
            NSString *r=key && self.hasReading ? _model.readings[key] : nil;

            BOOL updated=renderLabel(label,nil,t,r,_hideSource,_largeReading);
            if ([row respondsToSelector:@selector(accessibilitySelectedLyricLabel)]) {
                UILabel *selected=[row accessibilitySelectedLyricLabel];
                if (selected!=label && [selected isKindOfClass:UILabel.class] && [normalized(sourceLabel(selected).string) isEqual:norm])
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
        if (merged) [self applyNative];
    }];
}
- (void)update {
    if (_model!=tracks) { _model=tracks; [self applyNative]; [self generate]; }
    [self catalog];
}
- (NSString *)keyForRow:(UIView *)row normalizedText:(NSString *)text {
    NSString *boundKey=objc_getAssociatedObject(row,&rowLineKey);
    NSString *boundText=objc_getAssociatedObject(row,&rowTextKey);
    if (boundKey.length && [boundText isEqualToString:text]) return boundKey;
    NSArray *candidates=_keysByText[text];
    if (candidates.count<=1) return candidates.firstObject;
    UIView *scroll=row.superview;
    if ([scroll isKindOfClass:UIScrollView.class]) {
        NSArray *rows=[scroll.subviews sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            return [@(a.center.y) compare:@(b.center.y)];
        }];
        NSUInteger occ=0;
        for (UIView *sibling in rows) {
            if (![NSStringFromClass(sibling.class) hasSuffix:@".SyncedLyricsLineView"] || ![sibling respondsToSelector:@selector(accessibilityLyricLabel)]) continue;
            if (sibling==row) {
                return occ<candidates.count ? candidates[occ] : candidates.firstObject;
            }
            UILabel *sl=[sibling accessibilityLyricLabel];
            if ([sl isKindOfClass:UILabel.class] && [normalized(sourceLabel(sl).string) isEqualToString:text]) occ++;
        }
    }
    return candidates.firstObject;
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
    NSString *key=[self keyForRow:row normalizedText:text];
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
    [self applyNative];
    [self generate];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_timer invalidate]; _timer=nil;
    if (self.window) {
        __weak JTLyricsBindingView *weakSelf=self;
        _timer=[NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t){ refreshTime(); [weakSelf update]; }];
    }
}
- (void)nativeUpdate:(NSNotification *)n { if (n.object==_model) { [self reloadPrefs]; [self applyNative]; } }
- (void)attach:(UIView *)v {
    // Use window attachment for the refresh timer without adding a control or hit area.
    self.hidden=YES;
    self.userInteractionEnabled=NO;
    self.accessibilityElementsHidden=YES;
    [v addSubview:self];
    [self reloadPrefs];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(nativeUpdate:) name:@"JTNativeUpdated" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsChanged:) name:JTSettingsChangedNotification object:nil];
    _model=tracks;
    [self applyNative]; [self generate];
}
- (void)dealloc {
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end

static void bindNativeRow(UIView *row) {
    UIView *host=row.superview.superview;
    if (!host || !tracks || ![row respondsToSelector:@selector(accessibilityLyricLabel)]) return;
    for (UIView *v in host.subviews) if (v.tag==786318 && [v isKindOfClass:JTLyricsBindingView.class]) {
        [(JTLyricsBindingView *)v bindRow:row]; return;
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
    JTLyricsBindingView *panel=nil;
    for (UIView *v in host.subviews) {
        if (v.tag==786318 && [v isKindOfClass:JTLyricsBindingView.class]) { panel=(JTLyricsBindingView *)v; break; }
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
            refreshTime();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                LRCTracks *r=[[LRCTracks alloc] initWithData:copy];
                event([NSString stringWithFormat:@"lines=%lu lang=%@ writers=%lu translations=%lu readings=%lu",(unsigned long)r.lines.count,r.language ?: @"-",(unsigned long)r.songwriters.count,(unsigned long)r.translations.count,(unsigned long)r.readings.count]);
                dispatch_async(dispatch_get_main_queue(), ^{ if (generation==rev) {
                    tracks=r;
                    attachCatalogMetadata(r, NO);
                    for (NSInteger ms=350;ms<=1100;ms+=750) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,ms*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                            if (tracks!=r || ![result respondsToSelector:NSSelectorFromString(@"lyricsInfo")]) return;
                            NSUInteger before=r.translations.count;
                            includeNative([result valueForKey:@"lyricsInfo"],r);
                            if (r.translations.count!=before) [NSNotificationCenter.defaultCenter postNotificationName:@"JTNativeUpdated" object:r];
                        });
                    }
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
    JTLyricsBindingView *panel=[JTLyricsBindingView new]; panel.tag=786318; [panel attach:v];
    event(@"lyrics binding attached without button");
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
