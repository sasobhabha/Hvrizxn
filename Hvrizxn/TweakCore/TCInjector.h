#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// TweakCore injects dylibs into mobile processes using Terminus KRW via the
/// guarded exception-port executor. No ucred, SPTM, launchd or root-daemon
/// memory is modified.
@interface TCInjector : NSObject
+ (instancetype)shared;
- (BOOL)injectDylibAtPath:(NSString *)path
                   intoPID:(pid_t)pid
                 logBlock:(void (^ _Nullable)(NSString *line))logBlock
                    error:(NSError **)error;
- (BOOL)injectDylibsAtPaths:(NSArray<NSString *> *)paths
                    intoPID:(pid_t)pid
                   logBlock:(void (^ _Nullable)(NSString *line))logBlock
                      error:(NSError **)error;
- (BOOL)injectRegisteredTweaksIntoPID:(pid_t)pid
                             logBlock:(void (^ _Nullable)(NSString *line))logBlock
                                error:(NSError **)error;
- (BOOL)ensureSpringBoardHook:(NSError **)error;
- (BOOL)respringSpringBoard:(NSError **)error;
- (BOOL)requestRespring:(NSError **)error;
- (BOOL)tcRespring;
@end

/// Low-level override consumed by the TweakCore Duo executor.
FOUNDATION_EXPORT void TCSetDuoInjectionTarget(pid_t pid, const char *name);

NS_ASSUME_NONNULL_END
