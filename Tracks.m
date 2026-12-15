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
    NSInteger specialDepth, nestedDepth;
    NSString *role;
    NSMutableString *alternative;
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
    if (specialDepth) { specialDepth++; return; }
    if ([n isEqual:@"span"] && !track && element) {
        NSString *kind=a[@"ttm:role"] ?: a[@"role"];
        if ([kind isEqual:@"x-translation"] || [kind isEqual:@"x-roman"] || [kind isEqual:@"x-bg"]) {
            role=kind; specialDepth=1; alternative=[NSMutableString string]; return;
        }
        if (spanLoc!=NSNotFound) { nestedDepth++; return; }
    }
    if ([n isEqual:@"tt"]) {
        NSString *t=a[@"itunes:timing"] ?: a[@"timing"];
        if (t.length) _timing=[t copy];
    } else if ([n isEqual:@"translation"] || [n isEqual:@"transliteration"]) {
        track=n; lang=a[@"xml:lang"] ?: @"";
    } else if ([n isEqual:@"p"] || ([n isEqual:@"text"] && track)) {
        element=n; buffer=[NSMutableString string];
        key=a[@"for"] ?: a[@"itunes:key"] ?: a[@"xml:id"] ?: a[@"key"];
        start=stamp(a[@"begin"]); finish=stamp(a[@"end"]);
        if (!key.length && !track) key=[NSString stringWithFormat:@"jt-%lu",(unsigned long)_lines.count];
        currentWords=!track ? [NSMutableArray array] : nil;
        spanLoc=NSNotFound; spanStart=-1; spanEnd=-1;
    } else if ([n isEqual:@"span"] && !track && element && a[@"begin"]) {
        spanStart=stamp(a[@"begin"]);
        spanEnd=stamp(a[@"end"]);
        spanLoc=buffer.length;
    } else if ([n isEqual:@"br"]) [buffer appendString:@"\n"];
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s { if (specialDepth) [alternative appendString:s]; else [buffer appendString:s]; }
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
    if ([n isEqual:@"span"] && nestedDepth) { nestedDepth--; return; }
    if ([n isEqual:@"span"] && !track && spanLoc!=NSNotFound) {
        if (spanStart>=0 && spanEnd>spanStart && buffer.length>spanLoc) {
            double endT=spanEnd;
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

// Compare whole graphemes, retaining UTF-16 ranges used by NSAttributedString.
static NSString *foldLine(NSString *s, NSMutableArray *ranges) {
    NSMutableString *out=[NSMutableString string];
    [s enumerateSubstringsInRange:NSMakeRange(0,s.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *g,NSRange r,NSRange unused,BOOL *stop){
        if ([g rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location==NSNotFound) return;
        NSString *part=g.precomposedStringWithCanonicalMapping.lowercaseString;
        [out appendString:part];
        if (ranges) for (NSUInteger i=0;i<part.length;i++) [ranges addObject:[NSValue valueWithRange:r]];
    }];
    return out;
}
static NSArray *project(NSDictionary *line,NSString *text) {
    NSString *src=line[@"text"];
    if ([src isEqual:text]) return line[@"words"];
    NSMutableArray *a=[NSMutableArray array], *b=[NSMutableArray array];
    NSString *left=foldLine(src,a), *right=foldLine(text,b);
    if (!left.length || ![left isEqual:right]) return nil;
    NSMutableArray *mapped=[NSMutableArray array];
    NSUInteger i=0;
    for (NSDictionary *word in line[@"words"]) {
        NSUInteger start=[word[@"loc"] unsignedIntegerValue], end=start+[word[@"len"] unsignedIntegerValue];
        while (i<a.count && [a[i] rangeValue].location<start) i++;
        NSUInteger first=i;
        while (i<a.count && [a[i] rangeValue].location<end) i++;
        if (first==i) continue;
        NSRange r=NSUnionRange([b[first] rangeValue],[b[i-1] rangeValue]);
        [mapped addObject:@{@"start":word[@"start"],@"end":word[@"end"],@"loc":@(r.location),@"len":@(r.length)}];
    }
    return mapped;
}
// A second pass for small transcription differences, only after the track
// has passed the exact-text and time checks. Keep original TTML timestamps.
static NSDictionary *alignedPart(NSString *candidate, NSArray *segments, NSArray *keys, NSString *nativeText) {
    NSMutableArray *src=[NSMutableArray array], *dst=[NSMutableArray array];
    NSString *a=foldLine(candidate,src), *b=foldLine(nativeText,dst);
    NSUInteger m=a.length,n=b.length;
    if (MIN(m,n)<10 || MAX(m,n)>220 || MIN(m,n)*5<MAX(m,n)*4) return nil;
    // Longest common subsequence, retaining the original UTF-16 positions.
    NSUInteger stride=n+1;
    NSMutableData *storage=[NSMutableData dataWithLength:(m+1)*stride];
    uint8_t *d=storage.mutableBytes;
    for (NSUInteger i=1;i<=m;i++) for (NSUInteger j=1;j<=n;j++)
        d[i*stride+j]=[a characterAtIndex:i-1]==[b characterAtIndex:j-1] ?
            1+d[(i-1)*stride+j-1] : MAX(d[(i-1)*stride+j],d[i*stride+j-1]);
    NSUInteger common=d[m*stride+n];
    if (common*5<MAX(m,n)*4) return nil;
    NSUInteger map[220]={0};
    for (NSUInteger i=m,j=n;i && j;) {
        if ([a characterAtIndex:i-1]==[b characterAtIndex:j-1]) { map[i-1]=j; i--; j--; }
        else if (d[(i-1)*stride+j]>=d[i*stride+j-1]) i--;
        else j--;
    }
    NSMutableArray *mapped=[NSMutableArray array];
    NSUInteger pos=0,covered=0;
    for (NSDictionary *word in segments) {
        NSUInteger lo=[word[@"loc"] unsignedIntegerValue], hi=lo+[word[@"len"] unsignedIntegerValue];
        while (pos<m && [src[pos] rangeValue].location<lo) pos++;
        NSUInteger first=pos;
        while (pos<m && [src[pos] rangeValue].location<hi) pos++;
        if (pos==first || !map[first]) continue;
        BOOL intact=YES;
        for (NSUInteger j=first+1;j<pos;j++) if (map[j]!=map[first]+j-first) { intact=NO; break; }
        if (!intact) continue;
        NSRange range=NSUnionRange([dst[map[first]-1] rangeValue],[dst[map[pos-1]-1] rangeValue]);
        [mapped addObject:@{@"start":word[@"start"],@"end":word[@"end"],@"loc":@(range.location),@"len":@(range.length)}];
        covered+=pos-first;
    }
    if (mapped.count<2 || covered*2<n) return nil;
    return @{@"text":nativeText,@"words":mapped,@"parts":[keys copy],@"score":@(2.0*common/(m+n))};
}

- (NSUInteger)mergeSupplement:(LRCTracks *)other {
    if (!_lines.count || !other.lines.count || other==self) return 0;
    NSMutableDictionary *groups=[NSMutableDictionary dictionary];
    for (NSDictionary *row in other.lines) {
        NSString *name=foldLine(row[@"text"],nil);
        if (!name.length) continue;
        if (!groups[name]) groups[name]=[NSMutableArray array];
        [groups[name] addObject:row];
    }
    NSMutableDictionary *pairs=[NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<_lines.count;i++) {
        NSDictionary *line=_lines[i], *best=nil;
        NSMutableArray *candidates=groups[foldLine(line[@"text"],nil)];
        double distance=2.5;
        for (NSDictionary *row in candidates) {
            double gap=fabs([row[@"start"] doubleValue]-[line[@"start"] doubleValue]);
            if (gap<distance) { distance=gap; best=row; }
        }
        if (best) { pairs[@(i)]=best; [candidates removeObjectIdenticalTo:best]; }
    }
    // Some editions split one native line across consecutive timed phrases.
    NSMutableIndexSet *used=[NSMutableIndexSet indexSet];
    for (NSDictionary *match in pairs.allValues) {
        NSUInteger pos=[other.lines indexOfObjectIdenticalTo:match];
        if (pos!=NSNotFound) [used addIndex:pos];
    }
    for (NSUInteger i=0;i<_lines.count;i++) {
        if (pairs[@(i)]) continue;
        NSDictionary *line=_lines[i];
        NSString *target=foldLine(line[@"text"],nil);
        if (!target.length) continue;
        for (NSUInteger j=0;j<other.lines.count;j++) {
            if (fabs([other.lines[j][@"start"] doubleValue]-[line[@"start"] doubleValue])>=2.5) continue;
            NSMutableString *joined=[NSMutableString string];
            NSMutableArray *segments=[NSMutableArray array], *keys=[NSMutableArray array];
            for (NSUInteger n=j;n<MIN(j+4,other.lines.count);n++) {
                if ([used containsIndex:n]) break;
                NSDictionary *part=other.lines[n];
                NSString *partKey=part[@"key"];
                if (!partKey.length) break;
                for (NSDictionary *word in part[@"words"]) {
                    NSMutableDictionary *shifted=[word mutableCopy];
                    shifted[@"loc"]=@(joined.length+[word[@"loc"] unsignedIntegerValue]);
                    [segments addObject:shifted];
                }
                [joined appendString:part[@"text"]];
                [keys addObject:partKey];
                NSString *prefix=foldLine(joined,nil);
                if (![target hasPrefix:prefix]) break;
                if (n>j && [target isEqual:prefix]) {
                    pairs[@(i)]=@{@"text":joined,@"words":segments,@"parts":keys};
                    [used addIndexesInRange:NSMakeRange(j,n-j+1)];
                    break;
                }
            }
            if (pairs[@(i)]) break;
        }
    }
    // A single common chorus or unrelated edition must not select a file.
    if (pairs.count<MIN((NSUInteger)3,_lines.count) || pairs.count*2<_lines.count) return 0;
    if (pairs.count>=3 && pairs.count<_lines.count) {
        for (NSUInteger i=0;i<_lines.count;i++) {
            if (pairs[@(i)]) continue;
            NSDictionary *line=_lines[i], *best=nil;
            NSRange selected=NSMakeRange(0,0);
            double t=[line[@"start"] doubleValue], stop=[line[@"end"] doubleValue];
            for (NSUInteger j=0;j<other.lines.count;j++) {
                if ([used containsIndex:j] || fabs([other.lines[j][@"start"] doubleValue]-t)>2.0) continue;
                NSMutableString *joined=[NSMutableString string];
                NSMutableArray *segments=[NSMutableArray array], *keys=[NSMutableArray array];
                for (NSUInteger k=j;k<MIN(j+4,other.lines.count);k++) {
                    NSDictionary *part=other.lines[k];
                    if ([used containsIndex:k] || !part[@"key"] || (stop>t && [part[@"start"] doubleValue]>=stop+0.5)) break;
                    for (NSDictionary *word in part[@"words"]) {
                        NSMutableDictionary *shifted=[word mutableCopy];
                        shifted[@"loc"]=@(joined.length+[word[@"loc"] unsignedIntegerValue]);
                        [segments addObject:shifted];
                    }
                    [joined appendString:part[@"text"]];
                    [keys addObject:part[@"key"]];
                    NSDictionary *match=alignedPart(joined,segments,keys,line[@"text"]);
                    if ([match[@"score"] doubleValue]>[best[@"score"] doubleValue]) {
                        best=match;
                        selected=NSMakeRange(j,k-j+1);
                    }
                }
            }
            if (best) { pairs[@(i)]=best; [used addIndexesInRange:selected]; }
        }
    }

    for (NSNumber *idx in pairs) {
        NSDictionary *line=_lines[idx.unsignedIntegerValue], *extra=pairs[idx];
        NSString *k=line[@"key"], *from=extra[@"key"];
        NSArray *parts=extra[@"parts"] ?: @[from];
        NSMutableArray *translations=[NSMutableArray array], *readings=[NSMutableArray array];
        for (NSString *part in parts) {
            if (other.translations[part]) [translations addObject:other.translations[part]];
            if (other.readings[part]) [readings addObject:other.readings[part]];
        }
        if (!_translations[k] && translations.count==parts.count) _translations[k]=[translations componentsJoinedByString:@" "];
        if (!_readings[k] && readings.count==parts.count) _readings[k]=[readings componentsJoinedByString:@" "];
        if (line[@"words"] || !extra[@"words"]) continue;
        NSArray *words=project(extra,line[@"text"]);
        if (words.count) {
            NSMutableDictionary *row=[line mutableCopy];
            row[@"words"]=words;
            _lines[idx.unsignedIntegerValue]=row;
            _wordCount+=words.count;
        }
    }
    return pairs.count;
}
- (NSArray *)wordsForText:(NSString *)text time:(double)time {
    NSDictionary *best=nil;
    double distance=3;
    NSString *folded=nil;
    for (NSDictionary *row in _lines) {
        NSArray *words=row[@"words"];
        if (!words.count) continue;
        double wordStart=[words.firstObject[@"start"] doubleValue], end=[words.lastObject[@"end"] doubleValue];
        double gap=MAX(0,MAX(wordStart-time,time-end));
        if (gap>=distance) continue;
        if (![row[@"text"] isEqual:text]) {
            if (!folded) folded=foldLine(text,nil);
            if (!folded.length || ![folded isEqual:foldLine(row[@"text"],nil)]) continue;
        }
        best=row; distance=gap;
        if (!gap) break;
    }
    return best ? project(best,text) : nil;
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

// Community timing stays on device. Verify the actual line text and time before using it.
// Source: https://github.com/amll-dev/amll-ttml-db
- (NSUInteger)mergeAMLLFromDirectory:(NSString *)dir catalogID:(NSString *)song {
    if (self.wordCount || self.lines.count<3 || !dir.length) return 0;
    NSString *path=[dir stringByAppendingPathComponent:@"index.json"];
    NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    if (!data.length || data.length>16000000) return 0;
    NSDictionary *index=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![index isKindOfClass:NSDictionary.class]) return 0;
    NSDictionary *ids=index[@"ids"], *anchors=index[@"lines"];
    if (![ids isKindOfClass:NSDictionary.class] || ![anchors isKindOfClass:NSDictionary.class]) return 0;
    NSMutableOrderedSet *candidates=[NSMutableOrderedSet orderedSet];
    if (song.length && [ids[song] isKindOfClass:NSString.class]) [candidates addObject:ids[song]];
    NSCountedSet *votes=[NSCountedSet set];
    NSMutableSet *seen=[NSMutableSet set];
    for (NSDictionary *line in self.lines) {
        NSString *anchorKey=foldLine(line[@"text"],nil);
        if (!anchorKey.length || [seen containsObject:anchorKey]) continue;
        [seen addObject:anchorKey];
        NSArray *matches=anchors[anchorKey];
        if (![matches isKindOfClass:NSArray.class] || matches.count>24) continue;
        for (id code in matches) if ([code isKindOfClass:NSString.class]) [votes addObject:code];
    }
    NSArray *ranked=[votes.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger x=[votes countForObject:a], y=[votes countForObject:b];
        return x==y ? [b compare:a] : (x>y ? NSOrderedAscending : NSOrderedDescending);
    }];
    for (NSString *code in ranked) {
        if (candidates.count>=5 || [votes countForObject:code]<3) break;
        [candidates addObject:code];
    }
    for (NSString *code in candidates) {
        if (!code.length || code.length>8 || [code rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location!=NSNotFound) continue;
        NSString *file=[dir stringByAppendingPathComponent:[code stringByAppendingString:@".ttml"]];
        LRCTracks *extra=[[LRCTracks alloc] initWithData:[NSData dataWithContentsOfFile:file]];
        if (!extra.wordCount) continue;
        // mergeSupplement fills gaps only, preserving translations and readings already present.
        NSUInteger hits=[self mergeSupplement:extra];
        if (hits && self.wordCount) { _amllTiming=YES; return hits; }
    }
    return 0;
}

@end

