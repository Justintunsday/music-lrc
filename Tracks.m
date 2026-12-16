#import "Tracks.h"
static double stamp(NSString *s) {
    if (!s.length) return -1;
    double t=0;
    for (NSString *v in [s componentsSeparatedByString:@":"]) t=t*60+v.doubleValue;
    return [s hasSuffix:@"ms"] ? t/1000 : t;
}
@implementation LRCTracks {
    NSString *track, *key, *lang, *element;
    NSMutableString *buffer, *writerBuffer;
    BOOL inSongwriter;
    double start, finish;
    NSInteger specialDepth;
    NSString *role;
    NSMutableString *alternative;
    NSMutableDictionary *ranking;
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self=[super init]) || !data.length || data.length>4000000) return nil;
    _lines=[NSMutableArray array];
    _translations=[NSMutableDictionary dictionary];
    _readings=[NSMutableDictionary dictionary];
    _generatedTranslations=[NSMutableSet set];
    _generatedReadings=[NSMutableSet set];
    _songwriters=[NSMutableArray array];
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
    if (specialDepth) { specialDepth++; return; }
    if ([n isEqual:@"span"] && !track && element) {
        NSString *kind=a[@"ttm:role"] ?: a[@"role"];
        if ([kind isEqual:@"x-translation"] || [kind isEqual:@"x-roman"] || [kind isEqual:@"x-bg"]) {
            role=kind; specialDepth=1; alternative=[NSMutableString string]; return;
        }
    }
    if ([n isEqual:@"tt"]) {
        NSString *xmlLang=a[@"xml:lang"];
        if (xmlLang.length) _language=[xmlLang copy];
    } else if ([n isEqual:@"songwriter"]) {
        inSongwriter=YES; writerBuffer=[NSMutableString string];
    } else if ([n isEqual:@"translation"] || [n isEqual:@"transliteration"]) {
        track=n; lang=a[@"xml:lang"] ?: @"";
    } else if ([n isEqual:@"p"] || ([n isEqual:@"text"] && track)) {
        element=n; buffer=[NSMutableString string];
        key=a[@"for"] ?: a[@"itunes:key"] ?: a[@"xml:id"] ?: a[@"key"];
        start=stamp(a[@"begin"]); finish=stamp(a[@"end"]);
        if (!key.length && !track) key=[NSString stringWithFormat:@"jt-%lu",(unsigned long)_lines.count];
    } else if ([n isEqual:@"br"]) [buffer appendString:@"\n"];
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s {
    if (specialDepth) [alternative appendString:s];
    else if (inSongwriter) [writerBuffer appendString:s];
    else [buffer appendString:s];
}
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)q {
    NSString *n=[name componentsSeparatedByString:@":"].lastObject;
    if (specialDepth) {
        if (--specialDepth==0) {
            NSString *s=[alternative stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (s.length && key.length && ![role isEqual:@"x-bg"]) {
                NSMutableDictionary *map=[role isEqual:@"x-roman"] ? _readings : _translations;
                if (!map[key]) map[key]=s;
            }
            alternative=nil; role=nil;
        }
        return;
    }
    if ([n isEqual:@"songwriter"] && inSongwriter) {
        NSString *w=[writerBuffer stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (w.length && _songwriters.count<16) [_songwriters addObject:w];
        writerBuffer=nil; inSongwriter=NO;
        return;
    }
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
static NSString *foldLine(NSString *s) {
    NSMutableString *out=[NSMutableString string];
    [s enumerateSubstringsInRange:NSMakeRange(0,s.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *g,NSRange r,NSRange unused,BOOL *stop){
        if ([g rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location==NSNotFound) return;
        [out appendString:g.precomposedStringWithCanonicalMapping.lowercaseString];
    }];
    return out;
}
- (NSUInteger)mergeSupplement:(LRCTracks *)other {
    if (!_lines.count || !other.lines.count || other==self) return 0;
    NSMutableDictionary *groups=[NSMutableDictionary dictionary];
    for (NSDictionary *row in other.lines) {
        NSString *name=foldLine(row[@"text"]);
        if (!name.length) continue;
        if (!groups[name]) groups[name]=[NSMutableArray array];
        [groups[name] addObject:row];
    }
    NSMutableDictionary *pairs=[NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<_lines.count;i++) {
        NSDictionary *line=_lines[i], *best=nil;
        NSMutableArray *candidates=groups[foldLine(line[@"text"])];
        double distance=2.5;
        for (NSDictionary *row in candidates) {
            double gap=fabs([row[@"start"] doubleValue]-[line[@"start"] doubleValue]);
            if (gap<distance) { distance=gap; best=row; }
        }
        if (best) { pairs[@(i)]=best; [candidates removeObjectIdenticalTo:best]; }
    }
    if (pairs.count<MIN((NSUInteger)3,_lines.count) || pairs.count*2<_lines.count) return 0;
    for (NSNumber *idx in pairs) {
        NSDictionary *line=_lines[idx.unsignedIntegerValue], *extra=pairs[idx];
        NSString *k=line[@"key"], *from=extra[@"key"];
        if (!_translations[k] && other.translations[from]) _translations[k]=other.translations[from];
        if (!_readings[k] && other.readings[from]) _readings[k]=other.readings[from];
    }
    return pairs.count;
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
