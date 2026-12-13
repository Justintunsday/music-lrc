#import "CaptionClient.h"
int main(void) { @autoreleasepool {
    NSString *xml=@"<tt xmlns:itunes='urn:test'><head><metadata><iTunesMetadata><translations><translation xml:lang='zh'><text for='L1'>星光</text></translation></translations><transliterations><transliteration xml:lang='ja-Latn'><text for='L1'><span>ho</span><span>shi</span></text></transliteration></transliterations></iTunesMetadata></metadata></head><body><p itunes:key='L1' begin='00:01.50' end='3s'>星</p><p begin='4200ms'>空</p></body></tt>";
    LRCTracks *r=[[LRCTracks alloc] initWithData:[xml dataUsingEncoding:NSUTF8StringEncoding]];
    NSCAssert(r.lines.count==2 && ![r at:1] && ![r at:3] && [[r at:4.2][@"text"] isEqual:@"空"],@"timing");
    NSString *k=[r at:2][@"key"];
    NSCAssert([r.translations[k] isEqual:@"星光"] && [r.readings[k] isEqual:@"hoshi"],@"tracks");
    NSCAssert(![[LRCTracks alloc] initWithData:[@"<bad>" dataUsingEncoding:4]],@"malformed");
    NSCAssert([[CaptionClient endpoint:@"https://example.org"].path isEqual:@"/v1/chat/completions"],@"normalize");
    NSCAssert(![CaptionClient endpoint:@"http://example.org"],@"HTTPS only");
    NSDictionary *reply=@{@"choices":@[@{@"message":@{@"content":@"{\"0\":{\"translation\":\"星\",\"reading\":\"hoshi\"}}"}}]};
    NSData *data=[NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
    NSCAssert([CaptionClient decode:data count:1] && ![CaptionClient decode:data count:2],@"response validation");
    NSCAssert(![NSUserDefaults.standardUserDefaults boolForKey:@"JTCaption.consent"],@"opt in");
    return 0;
} }

