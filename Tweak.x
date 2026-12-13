#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "CaptionClient.h"

static LRCTracks *tracks;
static void event(NSString *message);
static NSUInteger generation;
typedef void (*LRCGetInfo)(dispatch_queue_t,void (^)(NSDictionary *));
static LRCGetInfo getInfo;
static double elapsed;
static NSString *item;
static CFAbsoluteTime parsed;
static void refreshTime(void) {
    if (!getInfo) return;
    getInfo(dispatch_get_main_queue(), ^(NSDictionary *info){
        NSString *identifier=[info[@"kMRMediaRemoteNowPlayingInfoUniqueIdentifier"] description] ?: info[@"kMRMediaRemoteNowPlayingInfoTitle"];
        if (identifier && ![item isEqual:identifier]) {
            if (item && CFAbsoluteTimeGetCurrent()-parsed>2) { ++generation; tracks=nil; [CaptionClient.shared cancel]; }
            item=[identifier copy];
            event(@"now playing item changed");
        }
        NSDate *date=info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
        double offset=[date isKindOfClass:NSDate.class] ? -date.timeIntervalSinceNow : 0;
        elapsed=[info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue]+offset*[info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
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
static void describeLRC(Class c) {
    if (!c) return;
    unsigned n=0;
    Ivar *vars=class_copyIvarList(c,&n);
    NSMutableString *out=[NSMutableString stringWithFormat:@"%@ : %@ fields",NSStringFromClass(c),NSStringFromClass(class_getSuperclass(c))];
    for (unsigned i=0;i<n;i++) [out appendFormat:@" %s:%s",ivar_getName(vars[i]),ivar_getTypeEncoding(vars[i]) ?: "?"];
    free(vars);
    Method *m=class_copyMethodList(c,&n);
    [out appendString:@" methods"];
    for (unsigned i=0;i<n;i++) [out appendFormat:@" %s",sel_getName(method_getName(m[i]))];
    free(m); event(out);
}
static void inspectLRC(UIView *v, int depth, NSMutableSet *seen) {
    if (depth>9) return;
    NSString *name=NSStringFromClass(v.class);
    if ([seen containsObject:name] && depth>=2) return;
    if ([name isEqual:@"MusicApplication.SyncedLyricsLineView"]) {
        for (NSString *key in @[@"accessibilityLyricLabel",@"accessibilitySelectedLyricLabel"]) {
            if (![v respondsToSelector:NSSelectorFromString(key)]) continue;
            id x=[v valueForKey:key];
            event([NSString stringWithFormat:@"%@ class %@",key,[x class]]);
            if ([x isKindOfClass:UILabel.class]) {
                UILabel *l=x;
                event([NSString stringWithFormat:@"text length %lu frame %@ fit %@ attrs %@",(unsigned long)l.text.length,NSStringFromCGRect(l.frame),NSStringFromCGSize([v sizeThatFits:v.bounds.size]),l.attributedText.length ? [l.attributedText attributesAtIndex:0 effectiveRange:NULL].allKeys : @[]]);
            }
        }
    }
    if (![seen containsObject:name] && [name containsString:@"Music"]) describeLRC(v.class);
    [seen addObject:name];
    event([NSString stringWithFormat:@"%d %@ %@ sub=%lu layers=%@",depth,name,NSStringFromCGRect(v.frame),(unsigned long)v.subviews.count,@(v.layer.sublayers.count)]);
    for (UIView *sub in v.subviews) inspectLRC(sub,depth+1,seen);
}
@interface LRCPanel : UIButton <UITableViewDataSource>
@property(nonatomic,copy) NSString *status;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) UITableView *list;
@property(nonatomic,strong) LRCTracks *model;
@property(nonatomic) NSInteger active;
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
- (void)message:(NSString *)s {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"自动翻译" message:s preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [[self presenter] presentViewController:a animated:YES completion:nil];
}
- (void)settings {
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
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ [self message:error]; });
            return;
        }
        [CaptionClient.shared cancel];
        [d setBool:NO forKey:@"JTCaption.consent"];
        [d setObject:url.absoluteString forKey:@"JTCaption.url"];
        [d setObject:model forKey:@"JTCaption.model"];
        [d setObject:f[3].text forKey:@"JTCaption.language"];
        self.status=nil; [self configure];
    }]];
    if ([d stringForKey:@"JTCaption.url"].length)
        [a addAction:[UIAlertAction actionWithTitle:@"删除当前密钥并停用" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            [CaptionClient.shared cancel];
            [d setBool:NO forKey:@"JTCaption.consent"];
            [CaptionClient.shared saveKey:@"" endpoint:[CaptionClient endpoint:values[0]]];
            self.status=nil; [self configure];
        }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [[self presenter] presentViewController:a animated:YES completion:nil];
}
- (void)generate {
    LRCTracks *current=_model;
    if (!current || !self.window || ![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"]) return;
    __weak LRCPanel *weakSelf=self;
    [CaptionClient.shared generate:current completion:^(NSString *status){
        LRCPanel *panel=weakSelf;
        if (!panel || current!=tracks) return;
        panel.status=status;
        [panel configure];
    }];
}
- (void)consent {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    if ([d boolForKey:@"JTCaption.consent"]) {
        [CaptionClient.shared cancel]; [d setBool:NO forKey:@"JTCaption.consent"];
        self.status=nil; [self configure]; return;
    }
    NSString *url=[d stringForKey:@"JTCaption.url"];
    if (!url.length) { [self settings]; return; }
    NSString *message=[NSString stringWithFormat:@"打开同步歌词时，会将缺少翻译或发音的歌词行发送至 %@，使用 %@ 生成%@翻译和拉丁注音。服务商可能收费。可随时在本菜单关闭。",url,[d stringForKey:@"JTCaption.model"],[d stringForKey:@"JTCaption.language"]];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"开启自动翻译？" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"允许并开启" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [d setBool:YES forKey:@"JTCaption.consent"];
        self.translated=YES; [d setBool:YES forKey:@"JTCaption.translated"];
        [self configure]; [self generate];
    }]];
    [[self presenter] presentViewController:a animated:YES completion:nil];
}
- (UIMenu *)llmMenu {
    __weak LRCPanel *w=self;
    UIAction *settings=[UIAction actionWithTitle:@"翻译设置" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil handler:^(UIAction *a){ [w settings]; }];
    UIAction *toggle=[UIAction actionWithTitle:@"LLM 自动翻译" image:[UIImage systemImageNamed:@"sparkles"] identifier:nil handler:^(UIAction *a){ [w consent]; }];
    BOOL on=[NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"];
    toggle.state=on ? UIMenuElementStateOn : UIMenuElementStateOff;
    NSMutableArray *options=[NSMutableArray arrayWithObjects:toggle,settings,nil];
    if ([[NSURL URLWithString:[NSUserDefaults.standardUserDefaults stringForKey:@"JTCaption.url"] ?: @""].host.lowercaseString isEqual:@"api.deepseek.com"]) {
        [options addObject:[UIAction actionWithTitle:@"测试连接（不发送歌词）" image:[UIImage systemImageNamed:@"checkmark.shield"] identifier:nil handler:^(UIAction *a){
            [CaptionClient.shared testDeepSeek:^(NSString *result){
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ [w message:result]; });
            }];
        }]];
    }
    if (on) {
        UIAction *retry=[UIAction actionWithTitle:self.status ?: @"重新请求" image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a){ [w generate]; }];
        [options addObject:retry];
    }
    return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:options];
}
- (void)configure {
    BOOL show=self.hasTranslation || self.hasReading;
    self.menu=[UIMenu menuWithTitle:@"翻译和发音" children:@[
        [self option:@"显示翻译" symbol:@"character.bubble" key:@"translated" allowed:_model.translations.count>0],
        [self option:@"显示发音" symbol:@"waveform" key:@"roman" allowed:_model.readings.count>0],
        [self option:@"隐藏原文" symbol:@"eye.slash" key:@"hideSource" allowed:show],
        [self option:@"放大发音" symbol:@"textformat.size" key:@"largeReading" allowed:self.hasReading], [self llmMenu]]];
    self.backgroundColor=[UIColor colorWithWhite:1 alpha:show ? 0.94 : 0.19];
    self.tintColor=show ? UIColor.blackColor : UIColor.whiteColor;
    self.accessibilityValue=show ? @"已开启" : @"未开启";
    _list.hidden=!show;
    for (UIView *v in self.superview.subviews) {
        if (v==self || v==_list) continue;
        if (show && !v.hidden) {
            objc_setAssociatedObject(v,@selector(configure),@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            v.hidden=YES;
        } else if (!show && objc_getAssociatedObject(v,@selector(configure))) {
            v.hidden=NO;
            objc_setAssociatedObject(v,@selector(configure),nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    _active=-2;
    [_list reloadData];
    [self update];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _model.lines.count;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"line" forIndexPath:path];
    NSDictionary *line=_model.lines[path.row];
    NSString *key=line[@"key"];
    NSString *reading=self.hasReading ? _model.readings[key] : nil;
    NSString *translation=self.hasTranslation ? _model.translations[key] : nil;
    NSMutableAttributedString *text=[NSMutableAttributedString new];
    BOOL large=reading && _largeReading;
    void (^append)(NSString *,BOOL)=^(NSString *s,BOOL big){
        if (!s.length) return;
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:text.length ? [@"\n" stringByAppendingString:s] : s attributes:@{
            NSFontAttributeName:[UIFont systemFontOfSize:big ? 26 : 17 weight:big ? UIFontWeightBold : UIFontWeightMedium],
            NSForegroundColorAttributeName:[UIColor colorWithWhite:1 alpha:path.row==self.active ? 1 : 0.46]}]];
    };
    if (reading) append(reading,large || _hideSource);
    if (!_hideSource || (!reading && !translation)) append(line[@"text"],!large);
    if (translation) append(translation,_hideSource && !reading);
    cell.backgroundColor=UIColor.clearColor;
    cell.textLabel.numberOfLines=0;
    cell.textLabel.attributedText=text;
    return cell;
}
- (void)update {
    if (_model!=tracks) { _model=tracks; _status=nil; [self configure]; [self generate]; return; }
    if (_list.hidden || !_model.lines.count) return;
    NSDictionary *line=[_model at:elapsed];
    NSInteger row=line ? (NSInteger)[_model.lines indexOfObjectIdenticalTo:line] : -1;
    if (row==_active) return;
    _active=row;
    [_list reloadData];
    if (row>=0 && row<(NSInteger)_model.lines.count && !_list.dragging && !_list.decelerating) {
        [_list scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
    }
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_timer invalidate]; _timer=nil;
    if (self.window) {
        __weak LRCPanel *weakSelf=self;
        _timer=[NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t){ refreshTime(); [weakSelf update]; }];
    }
}
- (void)attach:(UIView *)v {
    _list=[[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _list.translatesAutoresizingMaskIntoConstraints=NO;
    _list.backgroundColor=UIColor.clearColor;
    _list.separatorStyle=UITableViewCellSeparatorStyleNone;
    _list.allowsSelection=NO;
    _list.rowHeight=UITableViewAutomaticDimension;
    _list.estimatedRowHeight=95;
    _list.contentInset=UIEdgeInsetsMake(25,0,80,0);
    [_list registerClass:UITableViewCell.class forCellReuseIdentifier:@"line"];
    _list.dataSource=self;
    [v addSubview:_list];
    self.translatesAutoresizingMaskIntoConstraints=NO;
    self.layer.cornerRadius=21;
    self.showsMenuAsPrimaryAction=YES;
    self.accessibilityLabel=@"翻译和发音";
    [self setImage:[UIImage systemImageNamed:@"character.bubble.fill"] forState:0];
    [v addSubview:self];
    [NSLayoutConstraint activateConstraints:@[
        [_list.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:12],
        [_list.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-12],
        [_list.topAnchor constraintEqualToAnchor:v.topAnchor],
        [_list.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
        [self.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-23],
        [self.widthAnchor constraintEqualToConstant:42],
        [self.heightAnchor constraintEqualToConstant:42],
        [self.bottomAnchor constraintEqualToAnchor:v.safeAreaLayoutGuide.bottomAnchor constant:-55]]];
    for (NSString *key in @[@"translated",@"roman",@"hideSource",@"largeReading"]) {
        [self setValue:@([NSUserDefaults.standardUserDefaults boolForKey:[@"JTCaption." stringByAppendingString:key]]) forKey:key];
    }
    _model=tracks;
    [self configure]; [self generate];
}
@end
%group XML
%hook MSVLyricsTTMLParser
- (id)initWithTTMLData:(NSData *)data {
    id result=%orig;
    if (result) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            @try { id info=[result valueForKey:@"lyricsInfo"];
            NSArray *lines=[info valueForKey:@"lyricsLines"];
            event([NSString stringWithFormat:@"native lines=%lu langs=%lu map=%lu words=%lu keyed=%d",(unsigned long)lines.count,(unsigned long)[[info valueForKey:@"availableTranslations"] count],(unsigned long)[[info valueForKey:@"translationsMap"] count],(unsigned long)[[lines.firstObject valueForKey:@"words"] count],[lines.firstObject valueForKey:@"translationKey"]!=nil]); } @catch (NSException *e) { event(@"native summary unavailable"); }
        });
    }
    if (result && [data isKindOfClass:NSData.class]) {
        NSData *copy=[data copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            parsed=CFAbsoluteTimeGetCurrent(); NSUInteger rev=++generation;
            tracks=nil; [CaptionClient.shared cancel];
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                LRCTracks *r=[[LRCTracks alloc] initWithData:copy];
                event([NSString stringWithFormat:@"lines=%lu translations=%lu readings=%lu",(unsigned long)r.lines.count,(unsigned long)r.translations.count,(unsigned long)r.readings.count]);
                dispatch_async(dispatch_get_main_queue(), ^{ if (generation==rev) tracks=r; });
            });
        });
    }
    return result;
}
%end
%end

%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    NSString *name=NSStringFromClass(self.class);
    if (![name hasSuffix:@"SyncedLyricsViewController"]) return;
    UIView *v=self.view;
    if ([v viewWithTag:786318]) return;
    LRCPanel *panel=[LRCPanel new]; panel.tag=786318; [panel attach:v];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
        describeLRC(self.class);
        describeLRC(NSClassFromString(@"MSVLyricsSongInfo"));
        describeLRC(NSClassFromString(@"MSVLyricsTextElement"));
        describeLRC(NSClassFromString(@"MSVLyricsWord"));
        describeLRC(NSClassFromString(@"ICLyricsRequest"));
        describeLRC(NSClassFromString(@"ICLyricsResponse"));
        describeLRC(NSClassFromString(@"MSVLyricsLine"));
        describeLRC(NSClassFromString(@"MSVLyricsTTMLParser"));
        describeLRC(NSClassFromString(@"MPStoreLyricsRequest"));
        inspectLRC(v,0,[NSMutableSet set]);
    });
    event([@"panel " stringByAppendingString:name]);
}
%end
%ctor {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.Music"]) return;
        NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
        if (![prefs boolForKey:@"JTCaption.nativeProbe1"]) {
            [prefs setBool:NO forKey:@"JTCaption.consent"];
            [prefs setBool:YES forKey:@"JTCaption.nativeProbe1"];
        }
        %init;
        Class c=NSClassFromString(@"MSVLyricsTTMLParser");
        if (class_getInstanceMethod(c,NSSelectorFromString(@"initWithTTMLData:"))) {
            %init(XML);
            event(@"loaded parser enabled");
        } else event(@"parser unavailable");
        getInfo=(LRCGetInfo)dlsym(RTLD_DEFAULT,"MRMediaRemoteGetNowPlayingInfo");
        event(getInfo ? @"async clock enabled" : @"clock missing");
    }
}
