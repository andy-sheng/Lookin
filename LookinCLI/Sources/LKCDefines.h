//
//  LKCDefines.h
//  LookinCLI
//
//  https://lookin.work
//

#ifndef LKCDefines_h
#define LKCDefines_h

#import <Foundation/Foundation.h>

/// 上报给 LookinServer 的客户端版本号。server 端用它判断兼容行为（须 >= 1.0.4 才会下发 customInfo）
static NSString * const LKCClientReadableVersion = @"1.0.7";

#define LKCPrintErr(fmt, ...) fprintf(stderr, "%s\n", [[NSString stringWithFormat:fmt, ##__VA_ARGS__] UTF8String])
#define LKCPrintOut(fmt, ...) fprintf(stdout, "%s\n", [[NSString stringWithFormat:fmt, ##__VA_ARGS__] UTF8String])

#endif /* LKCDefines_h */
