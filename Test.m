#import "CaptionClient.h"
static int calls;
@interface LocalReply : NSURLProtocol
@end
@implementation LocalReply
+ (BOOL)canInitWithRequest:(NSURLRequest *)req { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)req { return req; }
- (void)stopLoading {}
- (void)startLoading {
    calls++;
    NSCAssert([self.request.URL.host isEqual:@"mock.invalid"] && [self.request.HTTPMethod isEqual:@"POST"],@"wrong request");
    NSDictionary *answer=@{@"0":@{@"translation":@"星光",@"reading":@"hoshi"}};
    NSString *s=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:answer options:0 error:nil] encoding:4];
    NSDictionary *body=@{@"choices":@[@{@"message":@{@"content":s}}]};
    NSHTTPURLResponse *response=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[NSJSONSerialization dataWithJSONObject:body options:0 error:nil]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end
int main(void) { @autoreleasepool {
    NSString *xml=@"<tt xmlns:itunes='urn:test'><head><metadata><iTunesMetadata><translations><translation xml:lang='zh'><text for='L1'>星光</text></translation></translations><transliterations><transliteration xml:lang='ja-Latn'><text for='L1'><span>ho</span><span>shi</span></text></transliteration></transliterations></iTunesMetadata></metadata></head><body><p itunes:key='L1' begin='00:01.50' end='3s'>星</p><p begin='4200ms'>空</p></body></tt>";
    LRCTracks *r=[[LRCTracks alloc] initWithData:[xml dataUsingEncoding:NSUTF8StringEncoding]];
    NSCAssert(r.lines.count==2 && ![r at:1] && ![r at:3] && [[r at:4.2][@"text"] isEqual:@"空"],@"timing");
    NSString *k=[r at:2][@"key"];
    NSCAssert([r.translations[k] isEqual:@"星光"] && [r.readings[k] isEqual:@"hoshi"],@"tracks");
    NSCAssert(![[LRCTracks alloc] initWithData:[@"<bad>" dataUsingEncoding:4]],@"malformed");
    NSString *wordXml=@"<tt xmlns:itunes='urn:test' itunes:timing='Word'><body><p itunes:key='W1' begin='1s' end='3s'><span begin='1s' end='1.8s'>Hel</span><span begin='1.8s' end='2.4s'>lo</span> <span begin='2.5s' end='3s'>world</span></p></body></tt>";
    LRCTracks *wr=[[LRCTracks alloc] initWithData:[wordXml dataUsingEncoding:NSUTF8StringEncoding]];
    NSArray *ws=wr.lines.firstObject[@"words"];
    NSCAssert([wr.timing isEqual:@"Word"] && wr.wordCount==3 && ws.count==3 && [ws[0][@"loc"] integerValue]==0 && [ws[0][@"len"] integerValue]==3 && [ws[2][@"loc"] integerValue]==6 && [ws[2][@"len"] integerValue]==5,@"word timing");
    NSCAssert([[CaptionClient endpoint:@"https://example.org"].path isEqual:@"/v1/chat/completions"],@"normalize");
    NSCAssert(![CaptionClient endpoint:@"http://example.org"],@"HTTPS only");
    NSDictionary *reply=@{@"choices":@[@{@"message":@{@"content":@"{\"0\":{\"translation\":\"星\",\"reading\":\"hoshi\"}}"}}]};
    NSData *data=[NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
    NSCAssert([CaptionClient decode:data count:1] && ![CaptionClient decode:data count:2],@"response validation");
    NSCAssert(![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"],@"opt in");
    NSString *side=@"<tt xmlns:ttm='urn:test'><body><p begin='1.1s' end='3s'><span begin='1.1s' end='2s'>Hi</span> <span begin='2s' end='3s'>猫</span><span ttm:role='x-translation'>你好</span><span ttm:role='x-roman'>Hi mao</span><span ttm:role='x-bg'><span begin='1s' end='2s'>ah</span></span></p></body></tt>";
    LRCTracks *local=[[LRCTracks alloc] initWithData:[side dataUsingEncoding:4]];
    LRCTracks *native=[[LRCTracks alloc] initWithData:[@"<tt><body><p begin='1s' end='3s'>Hi,  猫!</p></body></tt>" dataUsingEncoding:4]];
    NSCAssert(local.wordCount==2 && [local.lines.firstObject[@"text"] isEqual:@"Hi 猫"],@"isolate annotations");
    NSCAssert([native mergeSupplement:local]==1 && native.wordCount==2 && [native.translations[@"jt-0"] isEqual:@"你好"] && [native.readings[@"jt-0"] isEqual:@"Hi mao"],@"merge");
    NSArray *mapped=[native wordsForText:@"Hi, 猫!" time:2];
    NSCAssert([mapped.lastObject[@"loc"] intValue]==4 && ![native wordsForText:@"Hi 猫" time:20],@"native text projection and seek");
    NSCAssert(![native mergeSupplement:wr] && native.wordCount==2,@"reject unrelated content");
    NSString *split=@"<tt><body><p begin='1s'><span begin='1s' end='2s'>Hi</span></p><p begin='2s'><span begin='2s' end='3s'>猫</span></p></body></tt>";
    LRCTracks *fragments=[[LRCTracks alloc] initWithData:[split dataUsingEncoding:4]];
    LRCTracks *combined=[[LRCTracks alloc] initWithData:[@"<tt><body><p begin='1s'>Hi, 猫</p></body></tt>" dataUsingEncoding:4]];
    NSCAssert([combined mergeSupplement:fragments]==1 && combined.wordCount==2 && [combined.lines[0][@"words"][1][@"loc"] intValue]==4,@"split phrases");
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
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:5];
    while (!track.readings.count && limit.timeIntervalSinceNow>0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    NSCAssert(calls==1 && [track.translations[@"jt-0"] isEqual:@"原轨"] && [track.translations[@"jt-1"] isEqual:@"星光"] && track.readings.count==2,@"merge");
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
    NSCAssert([fresh restoreCached:again] && [again.translations[@"jt-0"] isEqual:@"星光"] && again.readings.count==2 && calls==1,@"offline disk hit");
    NSCAssert([fresh clearTranslations],@"clear");
    NSCAssert(![fresh restoreCached:[[LRCTracks alloc] initWithData:[sample dataUsingEncoding:4]]] && calls==1,@"offline miss after clear");
    return 0;
} }



