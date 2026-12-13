#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "Tracks.h"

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
            if (item && CFAbsoluteTimeGetCurrent()-parsed>2) { ++generation; tracks=nil; }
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
@interface LRCPanel : UIButton <UITableViewDataSource>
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
- (void)configure {
    BOOL show=self.hasTranslation || self.hasReading;
    self.menu=[UIMenu menuWithTitle:@"翻译和发音" children:@[
        [self option:@"显示翻译" symbol:@"character.bubble" key:@"translated" allowed:_model.translations.count>0],
        [self option:@"显示发音" symbol:@"waveform" key:@"roman" allowed:_model.readings.count>0],
        [self option:@"隐藏原文" symbol:@"eye.slash" key:@"hideSource" allowed:show],
        [self option:@"放大发音" symbol:@"textformat.size" key:@"largeReading" allowed:self.hasReading]]];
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
    if (_model!=tracks) { _model=tracks; [self configure]; return; }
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
    [self configure];
}
@end
%group XML
%hook MSVLyricsTTMLParser
- (id)initWithTTMLData:(NSData *)data {
    id result=%orig;
    if (result && [data isKindOfClass:NSData.class]) {
        NSData *copy=[data copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            parsed=CFAbsoluteTimeGetCurrent(); NSUInteger rev=++generation;
            tracks=nil;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                LRCTracks *r=[[LRCTracks alloc] initWithData:copy];
                NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:@"JTCaptionTest.ttml"];
                NSData *fixture=[NSData dataWithContentsOfFile:file];
                if (fixture.length) {
                    LRCTracks *test=[[LRCTracks alloc] initWithData:fixture];
                    if (test.lines.count) { r=test; event(@"LOCAL TEST FIXTURE"); }
                }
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
    event([@"panel " stringByAppendingString:name]);
}
%end
%ctor {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.Music"]) return;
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


