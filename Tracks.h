#import <Foundation/Foundation.h>
@interface LRCTracks : NSObject <NSXMLParserDelegate>
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *lines;
@property(nonatomic,strong) NSMutableDictionary *translations, *readings;
@property(nonatomic,copy) NSString *timing;
@property(nonatomic) NSUInteger wordCount;
- (instancetype)initWithData:(NSData *)data;
- (NSDictionary *)at:(double)time;
@end
