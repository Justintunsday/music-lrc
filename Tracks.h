#import <Foundation/Foundation.h>
@interface LRCTracks : NSObject <NSXMLParserDelegate>
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *lines;
@property(nonatomic,strong) NSMutableDictionary *translations, *readings;
- (instancetype)initWithData:(NSData *)data;
- (NSDictionary *)at:(double)time;
@end
