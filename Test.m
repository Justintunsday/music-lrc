#import "CaptionClient.h"
static int calls;
static int mode;
static NSMutableArray *capturedPayloads;

static NSData *readRequestBody(NSURLRequest *req) {
    if (req.HTTPBody.length) return req.HTTPBody;
    NSInputStream *stream=req.HTTPBodyStream;
    if (!stream) return nil;
    [stream open];
    NSMutableData *data=[NSMutableData data];
    uint8_t buf[4096];
    NSInteger n=0;
    while ((n=[stream read:buf maxLength:sizeof(buf)])>0) [data appendBytes:buf length:(NSUInteger)n];
    [stream close];
    return data;
}

@interface LocalReply : NSURLProtocol
@end
@implementation LocalReply
+ (BOOL)canInitWithRequest:(NSURLRequest *)req { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)req { return req; }
- (void)stopLoading {}
- (void)startLoading {
    calls++;
    NSCAssert([self.request.URL.host isEqual:@"mock.invalid"] && [self.request.HTTPMethod isEqual:@"POST"],@"wrong request");
    NSData *reqData=readRequestBody(self.request);
    NSDictionary *reqJson=reqData ? [NSJSONSerialization JSONObjectWithData:reqData options:0 error:nil] : nil;
    NSArray *msgs=reqJson[@"messages"];
    NSString *userStr=[msgs.lastObject isKindOfClass:NSDictionary.class] ? msgs.lastObject[@"content"] : @"{}";
    NSDictionary *userJson=[NSJSONSerialization JSONObjectWithData:[userStr dataUsingEncoding:4] options:0 error:nil];
    if (userJson) [capturedPayloads addObject:userJson];

    NSArray *lines=userJson[@"lines"];
    BOOL isRefine=lines.count && [lines.firstObject[@"src"] isKindOfClass:NSString.class];
    NSDictionary *payloadObj=nil;
    if (isRefine) {
        if (mode==2) {
            NSHTTPURLResponse *errRes=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:500 HTTPVersion:@"HTTP/1.1" headerFields:nil];
            [self.client URLProtocol:self didReceiveResponse:errRes cacheStoragePolicy:NSURLCacheStorageNotAllowed];
            [self.client URLProtocol:self didLoadData:[NSData data]];
            [self.client URLProtocolDidFinishLoading:self];
            return;
        }
        payloadObj=@{@"fixes":@{@"1":@{@"translation":@"精校译文1"},@"3":@{@"translation":@"精校译文3"}}};
    } else {
        NSMutableDictionary *items=[NSMutableDictionary dictionary];
        for (NSUInteger i=0;i<lines.count;i++) {
            NSString *tr=mode==3 ? @"新版译文" : [NSString stringWithFormat:@"星光%lu",(unsigned long)i];
            items[@(i).stringValue]=@{@"translation":tr,@"reading":@"hoshi"};
        }
        payloadObj=@{@"analysis":@"ok",@"items":items};
    }
    NSString *s=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:payloadObj options:0 error:nil] encoding:4];
    NSDictionary *body=@{@"choices":@[@{@"message":@{@"content":s}}]};
    NSHTTPURLResponse *response=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[NSJSONSerialization dataWithJSONObject:body options:0 error:nil]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

static void waitUntil(BOOL (^cond)(void)) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:5];
    while (!cond() && limit.timeIntervalSinceNow>0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

int main(void) { @autoreleasepool {
    capturedPayloads=[NSMutableArray array];
    NSString *xml=@"<tt xml:lang='ja' xmlns:itunes='urn:test'><head><metadata><iTunesMetadata><songwriters><songwriter>Tester</songwriter></songwriters><translations><translation xml:lang='zh'><text for='L1'>星光</text></translation></translations><transliterations><transliteration xml:lang='ja-Latn'><text for='L1'><span>ho</span><span>shi</span></text></transliteration></transliterations></iTunesMetadata></metadata></head><body><p itunes:key='L1' begin='00:01.50' end='3s'>星</p><p begin='4200ms'>空</p></body></tt>";
    LRCTracks *r=[[LRCTracks alloc] initWithData:[xml dataUsingEncoding:NSUTF8StringEncoding]];
    NSCAssert(r.lines.count==2 && ![r at:1] && ![r at:3] && [[r at:4.2][@"text"] isEqual:@"空"],@"timing");
    NSCAssert([r.language isEqual:@"ja"] && [r.songwriters isEqual:@[@"Tester"]],@"metadata");
    NSString *k=[r at:2][@"key"];
    NSCAssert([r.translations[k] isEqual:@"星光"] && [r.readings[k] isEqual:@"hoshi"],@"tracks");
    NSCAssert(![[LRCTracks alloc] initWithData:[@"<bad>" dataUsingEncoding:4]],@"malformed");
    NSCAssert([[CaptionClient endpoint:@"https://example.org"].path isEqual:@"/v1/chat/completions"],@"normalize");
    NSCAssert(![CaptionClient endpoint:@"http://example.org"],@"HTTPS only");

    NSArray *latinLines=@[@"As it was",@"Café résumé",@"Xin chào ♪"];
    NSArray *cjkLines=@[@"Hello",@"夜空の星"];
    NSArray *hangulLines=@[@"사랑해"];
    NSCAssert(![CaptionClient needsReadingForLines:latinLines],@"latin skips reading");
    NSCAssert([CaptionClient needsReadingForLines:cjkLines],@"cjk needs reading");
    NSCAssert([CaptionClient needsReadingForLines:hangulLines],@"hangul needs reading");

    NSDictionary *reply=@{@"choices":@[@{@"message":@{@"content":@"{\"0\":{\"translation\":\"星\",\"reading\":\"hoshi\"}}"}}]};
    NSData *data=[NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
    NSCAssert([CaptionClient decode:data count:1] && ![CaptionClient decode:data count:2],@"response validation");
    NSDictionary *structured=@{@"choices":@[@{@"message":@{@"content":@"<think>draft {ignore}</think>\n```json\n{\"analysis\":\"ok\",\"items\":{\"0\":{\"translation\":\"如常\"}}}\n```"}}]};
    NSDictionary *decoded=[CaptionClient decode:[NSJSONSerialization dataWithJSONObject:structured options:0 error:nil] count:1];
    NSCAssert([decoded[@"0"][@"translation"] isEqual:@"如常"] && [decoded[@"0"][@"reading"] isEqual:@""],@"structured decode with think strip");

    NSDictionary *fixesBody=@{@"choices":@[@{@"message":@{@"content":@"{\"fixes\":{\"0\":{\"translation\":\"改\"}}}"}}]};
    NSDictionary *fixes=[CaptionClient decodeFixes:[NSJSONSerialization dataWithJSONObject:fixesBody options:0 error:nil] count:2];
    NSDictionary *badFixesBody=@{@"choices":@[@{@"message":@{@"content":@"{\"fixes\":{\"9\":{\"translation\":\"x\"}}}"}}]};
    NSData *badFixesData=[NSJSONSerialization dataWithJSONObject:badFixesBody options:0 error:nil];
    NSCAssert([fixes[@"0"][@"translation"] isEqual:@"改"] && ![CaptionClient decodeFixes:badFixesData count:2],@"fixes validation");

    NSCAssert(![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"],@"opt in");
    NSString *side=@"<tt xmlns:ttm='urn:test'><body><p begin='1.1s' end='3s'>Hi 猫<span ttm:role='x-translation'>你好</span><span ttm:role='x-roman'>Hi mao</span><span ttm:role='x-bg'>ah</span></p></body></tt>";
    LRCTracks *local=[[LRCTracks alloc] initWithData:[side dataUsingEncoding:4]];
    LRCTracks *native=[[LRCTracks alloc] initWithData:[@"<tt><body><p begin='1s' end='3s'>Hi,  猫!</p></body></tt>" dataUsingEncoding:4]];
    NSCAssert([local.lines.firstObject[@"text"] isEqual:@"Hi 猫"],@"isolate annotations");
    NSCAssert([native mergeSupplement:local]==1 && [native.translations[@"jt-0"] isEqual:@"你好"] && [native.readings[@"jt-0"] isEqual:@"Hi mao"],@"merge");
    NSCAssert([[CaptionClient normalizedKey:@"  Bearer demo\n"] isEqual:@"demo"] && ![CaptionClient normalizedKey:@"a b"],@"key formatting");

    CaptionClient *client=CaptionClient.shared;
    NSURL *temp=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    [client setValue:temp forKey:@"cacheRoot"];
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.protocolClasses=@[LocalReply.class];
    [client setValue:[NSURLSession sessionWithConfiguration:config delegate:client delegateQueue:NSOperationQueue.mainQueue] forKey:@"session"];

    NSString *sample=@"<tt><body><p begin='1s'>星</p><p begin='2s'>星</p></body></tt>";
    LRCTracks *track=[[LRCTracks alloc] initWithData:[sample dataUsingEncoding:4]];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    [d setObject:@"https://mock.invalid/v1" forKey:@"JTCaption.url"];
    [d setObject:@"test" forKey:@"JTCaption.model"];
    [client generate:track completion:^(NSString *s){ abort(); }];
    NSCAssert(calls==0,@"disabled");
    [track.translations setObject:@"原轨" forKey:@"jt-0"];
    [d setBool:YES forKey:@"JTCaption.consent"];
    [client generate:track completion:^(NSString *s){}];
    waitUntil(^BOOL{ return track.readings.count==2; });
    NSCAssert(calls==1 && [track.translations[@"jt-0"] isEqual:@"原轨"] && [track.translations[@"jt-1"] isEqual:@"星光1"] && track.readings.count==2,@"merge");

    [track.readings removeAllObjects];
    [client generate:track completion:^(NSString *s){}];
    NSCAssert(track.readings.count==2 && calls==1,@"cache");

    [d removeObjectForKey:@"JTCaption.consent"];
    CaptionClient *fresh=[CaptionClient new];
    [fresh setValue:temp forKey:@"cacheRoot"];
    LRCTracks *again=[[LRCTracks alloc] initWithData:[sample dataUsingEncoding:4]];
    [d setObject:@"other" forKey:@"JTCaption.model"];
    NSCAssert(![fresh restoreCached:again],@"model isolation");
    [d setObject:@"test" forKey:@"JTCaption.model"];
    [d setObject:@"日本語" forKey:@"JTCaption.language"];
    NSCAssert(![fresh restoreCached:again],@"language isolation");
    [d removeObjectForKey:@"JTCaption.language"];
    NSCAssert([fresh restoreCached:again] && [again.translations[@"jt-0"] isEqual:@"星光0"] && again.readings.count==2 && calls==1,@"offline disk hit");
    NSCAssert([fresh clearTranslations],@"clear");
    NSCAssert(![fresh restoreCached:[[LRCTracks alloc] initWithData:[sample dataUsingEncoding:4]]] && calls==1,@"offline miss after clear");

    // Multi-line song (>=4 lines): chronological order, metadata, Pass 2 refinement, native preservation, force refresh
    [capturedPayloads removeAllObjects];
    calls=0;
    NSString *songXml=@"<tt xml:lang='en'><body><p begin='1s'>Line 0</p><p begin='2s'>Line 1</p><p begin='3s'>Line 2</p><p begin='4s'>Line 3</p><p begin='5s'>Line 4</p></body></tt>";
    LRCTracks *song=[[LRCTracks alloc] initWithData:[songXml dataUsingEncoding:4]];
    song.title=@"As It Was";
    song.artist=@"Harry Styles";
    song.translations[@"jt-0"]=@"原轨0";
    __block NSString *finalStatus=nil;
    [client translateOnce:song force:NO completion:^(NSString *s){ finalStatus=s; }];
    waitUntil(^BOOL{ return finalStatus.length && ![finalStatus hasPrefix:@"正在"]; });
    NSCAssert([finalStatus hasPrefix:@"生成完成"] && calls==2,@"two-pass refine");
    NSCAssert([capturedPayloads.firstObject[@"song"][@"title"] isEqual:@"As It Was"],@"song metadata");
    NSArray *sentLines=capturedPayloads.firstObject[@"lines"];
    NSCAssert(sentLines.count==5 && [sentLines[0][@"id"] isEqual:@"0"] && [sentLines[4][@"id"] isEqual:@"4"],@"ordered lines");
    NSCAssert([song.translations[@"jt-0"] isEqual:@"原轨0"],@"native preserved across pass 2");
    NSCAssert([song.translations[@"jt-1"] isEqual:@"精校译文1"] && [song.translations[@"jt-2"] isEqual:@"星光2"] && [song.translations[@"jt-3"] isEqual:@"精校译文3"],@"pass 2 fixes applied");

    // Pass 2 failure falls back gracefully to Pass 1 and persists
    mode=2;
    calls=0;
    finalStatus=nil;
    LRCTracks *fallbackSong=[[LRCTracks alloc] initWithData:[songXml dataUsingEncoding:4]];
    fallbackSong.title=@"Fallback";
    [client translateOnce:fallbackSong force:YES completion:^(NSString *s){ finalStatus=s; }];
    waitUntil(^BOOL{ return finalStatus.length && ![finalStatus hasPrefix:@"正在"]; });
    NSCAssert([finalStatus hasPrefix:@"生成完成"] && calls==2 && [fallbackSong.translations[@"jt-1"] isEqual:@"星光1"],@"pass 2 graceful fallback");

    // Force refresh ignores cache and overwrites prior LLM lines while keeping native tracks
    mode=3;
    calls=0;
    finalStatus=nil;
    [client translateOnce:song force:YES completion:^(NSString *s){ finalStatus=s; }];
    waitUntil(^BOOL{ return finalStatus.length && ![finalStatus hasPrefix:@"正在"]; });
    NSCAssert([finalStatus hasPrefix:@"生成完成"] && calls==2 && [song.translations[@"jt-0"] isEqual:@"原轨0"] && [song.translations[@"jt-2"] isEqual:@"新版译文"],@"force bypasses cache");
    return 0;
} }
