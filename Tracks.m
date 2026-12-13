#import "Tracks.h"
static double stamp(NSString *s) {
    if (!s.length) return -1;
    double t=0;
    for (NSString *v in [s componentsSeparatedByString:@":"]) t=t*60+v.doubleValue;
    return [s hasSuffix:@"ms"] ? t/1000 : t;
}
@implementation LRCTracks {
    NSString *track, *key, *lang, *element;
    NSMutableString *buffer;
    double start, finish;
    NSMutableDictionary *ranking;
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self=[super init]) || !data.length || data.length>4000000) return nil;
    _lines=[NSMutableArray array];
    _translations=[NSMutableDictionary dictionary];
    _readings=[NSMutableDictionary dictionary];
    ranking=[NSMutableDictionary dictionary];
    NSXMLParser *p=[[NSXMLParser alloc] initWithData:data];
    p.shouldResolveExternalEntities=NO;
    p.delegate=self;
    if (![p parse]) return nil;
    [_lines sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES]]];
    return self;
}
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
    NSString *n=[name componentsSeparatedByString:@":"].lastObject;
    if ([n isEqual:@"translation"] || [n isEqual:@"transliteration"]) {
        track=n; lang=a[@"xml:lang"] ?: @"";
    } else if ([n isEqual:@"p"] || ([n isEqual:@"text"] && track)) {
        element=n; buffer=[NSMutableString string];
        key=a[@"for"] ?: a[@"itunes:key"] ?: a[@"xml:id"] ?: a[@"key"];
        start=stamp(a[@"begin"]); finish=stamp(a[@"end"]);
    } else if ([n isEqual:@"br"]) [buffer appendString:@"\n"];
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s { [buffer appendString:s]; }
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)q {
    NSString *n=[name componentsSeparatedByString:@":"].lastObject;
    if ([n isEqual:element]) {
        NSString *s=[buffer stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (track && key.length && s.length) {
            NSString *idKey=[track stringByAppendingString:key];
            NSString *pref=NSLocale.preferredLanguages.firstObject;
            NSInteger score=[pref hasPrefix:lang] && lang.length ? 3 : [lang hasPrefix:[pref componentsSeparatedByString:@"-"].firstObject] ? 2 : 1;
            if ([ranking[idKey] integerValue]<score) {
                ranking[idKey]=@(score);
                NSMutableDictionary *map=[track isEqual:@"translation"] ? _translations : _readings;
                map[key]=s;
            }
        } else if (!track && start>=0 && s.length) {
            [_lines addObject:@{@"start":@(start),@"end":@(finish),@"key":key.length ? key : [NSString stringWithFormat:@"jt-%lu",(unsigned long)_lines.count],@"text":s}];
        }
        buffer=nil; element=nil;
    }
    if ([n isEqual:track]) track=nil;
}
- (NSDictionary *)at:(double)t {
    NSInteger lo=0, hi=_lines.count;
    while (lo<hi) {
        NSInteger mid=(lo+hi)/2;
        if ([_lines[mid][@"start"] doubleValue]<=t) lo=mid+1;
        else hi=mid;
    }
    if (!lo) return nil;
    NSDictionary *line=_lines[lo-1];
    return [line[@"end"] doubleValue]>0 && [line[@"end"] doubleValue]<=t ? nil : line;
}
@end

