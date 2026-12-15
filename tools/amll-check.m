#import "Tracks.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
@interface JTSweepLine : NSObject
@property(nonatomic,strong) CAGradientLayer *gradient;
@end
@interface JTWordSweep : NSObject
@property(nonatomic,strong) NSMutableArray<JTSweepLine *> *rows;
- (instancetype)initWithLabel:(UILabel *)label source:(NSRange)source words:(NSArray *)words;
- (void)advance:(double)time;
@end

#define S(x) [NSString stringWithUTF8String:x]
#define Check(x) do { if(!(x)){printf("FAIL %d\n",__LINE__);return 2;} } while(0)
int main(int argc,char **argv){@autoreleasepool{
setbuf(stdout,NULL);
Check(argc==3);
Check(dlopen(argv[1],RTLD_NOW));
Class cls=NSClassFromString(S("LRCTracks"));
NSString *dir=S(argv[2]);
NSDictionary *index=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:S("index.json")]] options:0 error:NULL];
for(NSString *sid in @[S("1468058171"),S("1118757877"),S("41737859")]){
 NSString *name=[index[S("ids")][sid] stringByAppendingString:S(".ttml")];
 NSData *data=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
 LRCTracks *src=[[cls alloc]initWithData:data];
 Check(src.wordCount>0);
 NSMutableString *lineXml=[NSMutableString stringWithString:S("<tt><body>")];
 for(NSDictionary *row in src.lines){
  NSString *text=row[S("text")];
  [lineXml appendFormat:S("<p begin='%.3fs' end='%.3fs'><![CDATA[%@]]></p>"),[row[S("start")] doubleValue],[row[S("end")] doubleValue],text];
 }
 [lineXml appendString:S("</body></tt>")];
 for(int mode=0;mode<2;mode++){
  LRCTracks *r=[[cls alloc]initWithData:[lineXml dataUsingEncoding:NSUTF8StringEncoding]];
  Check(r && r.wordCount==0);
  double t=CFAbsoluteTimeGetCurrent();
  NSUInteger hits=[r mergeAMLLFromDirectory:dir catalogID:mode?nil:sid];
  printf("%s %s lines=%lu matched=%lu words=%lu time=%.1fms\n",sid.UTF8String,mode?"offline":"ID",(unsigned long)r.lines.count,(unsigned long)hits,(unsigned long)r.wordCount,1000*(CFAbsoluteTimeGetCurrent()-t));
  Check(hits && r.wordCount && r.amllTiming);
  if (!mode){
    int painted=0;
    for(NSDictionary *line in r.lines) @autoreleasepool {
      NSString *text=line[S("text")];
      NSArray *words=line[S("words")];
      if (!words.count) continue;
      double a=[words.firstObject[S("start")] doubleValue], b=[words.lastObject[S("end")] doubleValue];
      if(b<=a)continue;
      words=[r wordsForText:text time:a];
      if (!words.count) continue;
      UILabel *label=[[UILabel alloc]initWithFrame:CGRectMake(0,0,330,480)];
      label.numberOfLines=0;
      label.attributedText=[[NSAttributedString alloc]initWithString:text attributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:28],NSForegroundColorAttributeName:UIColor.whiteColor}];
      JTWordSweep *s=[[NSClassFromString(S("JTWordSweep")) alloc]initWithLabel:label source:NSMakeRange(0,text.length) words:words];
      Check(s.rows.count);
      [s advance:a-0.1]; CGFloat initial=s.rows.firstObject.gradient.startPoint.x;
      [s advance:(a+b)*0.5]; CGFloat mid=s.rows.firstObject.gradient.startPoint.x;
      [s advance:(a+b)*0.5]; Check(mid==s.rows.firstObject.gradient.startPoint.x);
      [s advance:b+0.1]; Check(s.rows.firstObject.gradient.startPoint.x>initial);
      [s advance:a-0.1]; Check(s.rows.firstObject.gradient.startPoint.x==initial);
      painted++;
    }
    printf("sweep pause rewind PASS rows=%d\n",painted);
    Check(painted>0);
  }
  Check(![r mergeAMLLFromDirectory:dir catalogID:sid]);
 }
}
NSString *none=S("<tt><body><p begin='1s'>unrelatedalpha</p><p begin='3s'>unrelatedbeta</p><p begin='5s'>unrelatedgamma</p></body></tt>");
LRCTracks *r=[[cls alloc]initWithData:[none dataUsingEncoding:NSUTF8StringEncoding]];
Check(r && ![r mergeAMLLFromDirectory:dir catalogID:S("1468058171")] && r.wordCount==0);
puts("wrong edition rejected PASS");
return 0;
}}
