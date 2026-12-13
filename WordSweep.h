#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

// One moving alpha edge per visual line, leaving the native label untouched.
@interface JTSweepLine : NSObject
@property(nonatomic,strong) CAGradientLayer *gradient;
@property(nonatomic,strong) NSMutableArray<NSArray<NSNumber *> *> *intervals;
@end
@implementation JTSweepLine
@end

@interface JTWordSweep : NSObject
@property(nonatomic,strong) CALayer *mask;
@property(nonatomic,strong) NSArray *segments;
@property(nonatomic,strong) NSMutableArray<JTSweepLine *> *rows;
@end

@implementation JTWordSweep
- (instancetype)initWithLabel:(UILabel *)label source:(NSRange)source words:(NSArray *)words {
    if (!(self=[super init])) return nil;
    CGFloat width=label.bounds.size.width;
    if (width<1 || label.bounds.size.height<1 || NSMaxRange(source)>label.attributedText.length) return nil;
    _segments=words;
    _rows=[NSMutableArray array];
    _mask=[CALayer layer];
    _mask.frame=label.bounds;
    NSTextStorage *storage=[[NSTextStorage alloc] initWithAttributedString:label.attributedText];
    // UILabel wraps multiline text even when the inherited paragraph truncates.
    // TextKit needs the wrapping mode on each paragraph, including its newline.
    [label.attributedText enumerateAttribute:NSParagraphStyleAttributeName inRange:NSMakeRange(0,storage.length) options:0 usingBlock:^(NSParagraphStyle *style,NSRange range,BOOL *stop) {
        NSMutableParagraphStyle *wrapping=[style mutableCopy] ?: [NSMutableParagraphStyle new];
        wrapping.lineBreakMode=NSLineBreakByWordWrapping;
        [storage addAttribute:NSParagraphStyleAttributeName value:wrapping range:range];
    }];
    NSLayoutManager *layout=[NSLayoutManager new];
    NSTextContainer *box=[[NSTextContainer alloc] initWithSize:CGSizeMake(width,CGFLOAT_MAX)];
    box.lineFragmentPadding=0;
    box.lineBreakMode=NSLineBreakByWordWrapping;
    box.maximumNumberOfLines=label.numberOfLines;
    [layout addTextContainer:box];
    [storage addLayoutManager:layout];
    [layout ensureLayoutForTextContainer:box];
    CGFloat dy=round((label.bounds.size.height-[layout usedRectForTextContainer:box].size.height)/2);
    NSRange glyphs=[layout glyphRangeForCharacterRange:source actualCharacterRange:NULL];
    UIBezierPath *outside=[UIBezierPath bezierPathWithRect:_mask.bounds];
    [layout enumerateLineFragmentsForGlyphRange:glyphs usingBlock:^(CGRect fragment, CGRect usedRect, NSTextContainer *container, NSRange line, BOOL *stop) {
        JTSweepLine *row=[JTSweepLine new];
        row.intervals=[NSMutableArray array];
        for (NSDictionary *word in words) {
            NSRange chars=NSMakeRange(source.location+[word[@"loc"] unsignedIntegerValue],[word[@"len"] unsignedIntegerValue]);
            if (!chars.length || NSMaxRange(chars)>NSMaxRange(source)) continue;
            NSRange total=[layout glyphRangeForCharacterRange:chars actualCharacterRange:NULL];
            NSRange part=NSIntersectionRange(line,total);
            if (!part.length) continue;
            CGRect region=[layout boundingRectForGlyphRange:part inTextContainer:container];
            double start=[word[@"start"] doubleValue], duration=[word[@"end"] doubleValue]-start;
            double a=start+duration*(part.location-total.location)/total.length;
            double b=start+duration*(NSMaxRange(part)-total.location)/total.length;
            if (b>a) [row.intervals addObject:@[@(a),@(b),@(CGRectGetMinX(region)),@(CGRectGetMaxX(region))]];
        }
        if (!row.intervals.count) return;
        CGFloat top=round(CGRectGetMinY(fragment))+dy;
        CGRect strip=CGRectMake(0,top,width,round(CGRectGetMaxY(fragment))+dy-top);
        [outside appendPath:[UIBezierPath bezierPathWithRect:strip]];
        row.gradient=[CAGradientLayer layer];
        row.gradient.frame=strip;
        row.gradient.colors=@[(id)UIColor.whiteColor.CGColor,(id)[UIColor colorWithWhite:1 alpha:0.42].CGColor];
        [self.mask addSublayer:row.gradient];
        [self.rows addObject:row];
    }];
    if (!_rows.count) return nil;
    CAShapeLayer *unchanged=[CAShapeLayer layer];
    unchanged.frame=_mask.bounds;
    unchanged.fillRule=kCAFillRuleEvenOdd;
    unchanged.path=outside.CGPath;
    [_mask addSublayer:unchanged];
    return self;
}
- (void)advance:(double)time {
    CGFloat width=_mask.bounds.size.width;
    for (JTSweepLine *row in _rows) {
        CGFloat x=-10;
        for (NSArray<NSNumber *> *span in row.intervals) {
            double start=span[0].doubleValue, end=span[1].doubleValue;
            if (time<start) break;
            CGFloat left=span[2].doubleValue, right=span[3].doubleValue;
            if (time<end) {
                x=left+(right-left)*(time-start)/(end-start);
                break;
            }
            x=right;
        }
        if (time>=row.intervals.lastObject[1].doubleValue) x=width+10;
        row.gradient.startPoint=CGPointMake((x-9)/width,0.5);
        row.gradient.endPoint=CGPointMake((x+9)/width,0.5);
    }
}
@end
