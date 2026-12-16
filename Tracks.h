#import <Foundation/Foundation.h>
@interface LRCTracks : NSObject <NSXMLParserDelegate>
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *lines;
@property(nonatomic,strong) NSMutableDictionary *translations, *readings;
@property(nonatomic,strong) NSMutableSet<NSString *> *generatedTranslations, *generatedReadings;
@property(nonatomic,strong) NSMutableArray<NSString *> *songwriters;
@property(nonatomic,copy) NSString *language, *title, *artist;
- (instancetype)initWithData:(NSData *)data;
- (NSUInteger)mergeSupplement:(LRCTracks *)other;
- (NSDictionary *)at:(double)time;
@end
