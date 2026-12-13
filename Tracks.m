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
    double spanStart, spanEnd;
    NSUInteger spanLoc;
    NSMutableArray<NSDictionary *> *currentWords;
    NSMutableDictionary *ranking;
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self=[super init]) || !data.length || data.length>4000000) return nil;
    _lines=[NSMutableArray array];
    _translations=[NSMutableDictionary dictionary];
    _readings=[NSMutableDictionary dictionary];
    _timing=@"";
    ranking=[NSMutableDictionary dictionary];
    spanLoc=NSNotFound; spanStart=-1; spanEnd=-1;
    NSXMLParser *p=[[NSXMLParser alloc] initWithData:data];
    p.shouldResolveExternalEntities=NO;
    p.delegate=self;
    if (![p parse]) return nil;
    [_lines sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES]]];
    return self;
}
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
    NSString *n=[name componentsSeparatedByString:@":"].lastObject;
    if ([n isEqual:@"tt"]) {
        NSString *t=a[@"itunes:timing"] ?: a[@"timing"];
        if (t.length) _timing=[t copy];
    } else if ([n isEqual:@"translation"] || [n isEqual:@"transliteration"]) {
        track=n; lang=a[@"xml:lang"] ?: @"";
    } else if ([n isEqual:@"p"] || ([n isEqual:@"text"] && track)) {
        element=n; buffer=[NSMutableString string];
        key=a[@"for"] ?: a[@"itunes:key"] ?: a[@"xml:id"] ?: a[@"key"];
        start=stamp(a[@"begin"]); finish=stamp(a[@"end"]);
        currentWords=!track ? [NSMutableArray array] : nil;
        spanLoc=NSNotFound; spanStart=-1; spanEnd=-1;
    } else if ([n isEqual:@"span"] && !track && element && a[@"begin"]) {
        spanStart=stamp(a[@"begin"]);
        spanEnd=stamp(a[@"end"]);
        spanLoc=buffer.length;
    } else if ([n isEqual:@"br"]) [buffer appendString:@"\n"];
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s { [buffer appendString:s]; }
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)q {
    NSString *n=[name componentsSeparatedByString:@":"].lastObject;
    if ([n isEqual:@"span"] && !track && spanLoc!=NSNotFound) {
        if (spanStart>=0 && buffer.length>spanLoc) {
            double endT=spanEnd>spanStart ? spanEnd : (spanStart+0.25);
            [currentWords addObject:@{@"start":@(spanStart),@"end":@(endT),@"loc":@(spanLoc),@"len":@(buffer.length-spanLoc)}];
        }
        spanLoc=NSNotFound; spanStart=-1; spanEnd=-1;
    }
    if ([n isEqual:element]) {
        NSCharacterSet *ws=NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSUInteger lead=0;
        while (lead<buffer.length && [ws characterIsMember:[buffer characterAtIndex:lead]]) lead++;
        NSString *s=[buffer stringByTrimmingCharactersInSet:ws];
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
            NSMutableArray *words=[NSMutableArray array];
            for (NSDictionary *w in currentWords) {
                NSInteger loc=[w[@"loc"] integerValue]-(NSInteger)lead;
                NSInteger len=[w[@"len"] integerValue];
                if (loc<0) { len+=loc; loc=0; }
                if (loc>=(NSInteger)s.length || len<=0) continue;
                if (loc+len>(NSInteger)s.length) len=(NSInteger)s.length-loc;
                [words addObject:@{@"start":w[@"start"],@"end":w[@"end"],@"loc":@(loc),@"len":@(len)}];
            }
            _wordCount+=words.count;
            NSMutableDictionary *entry=[@{@"start":@(start),@"end":@(finish),@"key":key.length ? key : [NSString stringWithFormat:@"jt-%lu",(unsigned long)_lines.count],@"text":s} mutableCopy];
            if (words.count) entry[@"words"]=words;
            [_lines addObject:entry];
        }
        buffer=nil; element=nil; currentWords=nil; spanLoc=NSNotFound;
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

