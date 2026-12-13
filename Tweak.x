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
@interface LRCPanel : UIVisualEffectView
@property(nonatomic,strong) UILabel *caption;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) UIButton *translation, *reading;
@end
@implementation LRCPanel
- (UIButton *)button:(NSString *)title {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:0];
    b.tintColor=UIColor.whiteColor;
    b.layer.cornerRadius=12;
    [b addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)toggle:(UIButton *)b {
    b.selected=!b.selected; b.backgroundColor=b.selected ? [UIColor colorWithWhite:1 alpha:0.24] : UIColor.clearColor;
    event([NSString stringWithFormat:@"toggle %@ %d",b.currentTitle,b.selected]);
    [self update];
}
- (void)update {
    if (!_translation.selected && !_reading.selected) { _caption.hidden=YES; return; }
    _caption.hidden=NO;
    if (!tracks.lines.count) { _caption.text=@"等待同步歌词"; return; }
    NSDictionary *line=[tracks at:elapsed];
    NSString *k=line[@"key"] ?: @"";
    NSMutableArray *parts=[NSMutableArray array];
    if (_reading.selected) {
        if (tracks.readings[k]) [parts addObject:tracks.readings[k]];
        else if (!tracks.readings.count) [parts addObject:@"未收到发音轨道"];
    }
    if (_translation.selected) {
        if (tracks.translations[k]) [parts addObject:tracks.translations[k]];
        else if (!tracks.translations.count) [parts addObject:@"未收到翻译轨道"];
    }
    _caption.text=[parts componentsJoinedByString:@"\n"];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_timer invalidate]; _timer=nil;
    if (self.window) {
        __weak LRCPanel *weakSelf=self;
        _timer=[NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *t){ refreshTime(); [weakSelf update]; }];
    }
}
- (instancetype)init {
    if (!(self=[super initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]])) return nil;
    self.clipsToBounds=YES; self.layer.cornerRadius=18;
    _translation=[self button:@"翻译"]; _reading=[self button:@"发音"];
    UIStackView *bar=[[UIStackView alloc] initWithArrangedSubviews:@[_translation,_reading]];
    bar.distribution=UIStackViewDistributionFillEqually;
    [bar.heightAnchor constraintEqualToConstant:40].active=YES;
    _caption=[UILabel new]; _caption.hidden=YES; _caption.textColor=UIColor.whiteColor;
    _caption.textAlignment=NSTextAlignmentCenter; _caption.numberOfLines=4;
    _caption.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[bar,_caption]];
    stack.axis=UILayoutConstraintAxisVertical; stack.translatesAutoresizingMaskIntoConstraints=NO;
    [self.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
        [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:10],
        [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-10]]];
    return self;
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
    LRCPanel *panel=[LRCPanel new]; panel.tag=786318; panel.translatesAutoresizingMaskIntoConstraints=NO;
    [v addSubview:panel];
    [NSLayoutConstraint activateConstraints:@[
        [panel.centerXAnchor constraintEqualToAnchor:v.centerXAnchor],
        [panel.widthAnchor constraintEqualToAnchor:v.widthAnchor multiplier:0.88],
        [panel.bottomAnchor constraintEqualToAnchor:v.safeAreaLayoutGuide.bottomAnchor constant:-65]]];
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
