#import "Tracks.h"
@interface CaptionClient : NSObject <NSURLSessionTaskDelegate>
+ (instancetype)shared;
+ (NSURL *)endpoint:(NSString *)raw;
+ (NSDictionary *)decode:(NSData *)response count:(NSInteger)n;
- (BOOL)saveKey:(NSString *)key endpoint:(NSURL *)url;
+ (NSString *)normalizedKey:(NSString *)value;
- (void)testDeepSeek:(void (^)(NSString *))done;
- (void)translateOnce:(LRCTracks *)tracks completion:(void (^)(NSString *status))done;
- (BOOL)restoreCached:(LRCTracks *)tracks;
- (BOOL)clearTranslations;
- (void)cancel;
- (void)generate:(LRCTracks *)tracks completion:(void (^)(NSString *status))done;
@end
