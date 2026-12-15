#import <Foundation/Foundation.h>
@interface LRCTracks : NSObject <NSXMLParserDelegate>
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *lines;
@property(nonatomic,strong) NSMutableDictionary *translations, *readings;
@property(nonatomic,copy) NSString *timing;
@property(nonatomic) NSUInteger wordCount;
- (instancetype)initWithData:(NSData *)data;
- (NSUInteger)mergeSupplement:(LRCTracks *)other;
- (NSArray *)wordsForText:(NSString *)text time:(double)time;
- (NSDictionary *)at:(double)time;
@property(nonatomic,readonly) BOOL amllTiming;
- (NSUInteger)mergeAMLLFromDirectory:(NSString *)dir catalogID:(NSString *)song;
@end
