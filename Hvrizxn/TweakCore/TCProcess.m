#import "TCProcess.h"
#import "TCKernel.h"

// Terminus profile layouts for iPhone14,2 / 24A446 and iPhone18,1 / 24A446.
enum { TCProcPIDTBSDINFO = 3 };
extern int proc_pidinfo(int, int, uint64_t, void *, int);

static const uint64_t kA15Allproc = 0xfffffff00ad74580ULL;
static const uint64_t kH18Allproc = 0xfffffe000b79c840ULL;
static const uint32_t kProcPidOffset = 0x60;
static const uint32_t kProcNameOffset = 0x56d;
static const uint32_t kProcTaskOffset = 0x768;
static const uint32_t kProcNextOffset = 0x0;

typedef struct {
    uint32_t flags;
    uint32_t status;
    uint32_t xstatus;
    uint32_t pid;
    uint32_t ppid;
    uid_t uid;
    gid_t gid;
    uid_t ruid;
    gid_t rgid;
    uid_t svuid;
    gid_t svgid;
    uint32_t reserved;
    char command[16];
    char name[32];
    uint32_t nfiles;
    uint32_t pgid;
    uint32_t pjobc;
    uint32_t tdev;
    uint32_t tpgid;
    int32_t nice;
    uint64_t startSeconds;
    uint64_t startMicroseconds;
} TCProcBSDInfo;

@implementation TCProcessInfo
@end

@implementation TCProcess

+ (instancetype)shared {
    static TCProcess *process;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ process = [TCProcess new]; });
    return process;
}

- (uint64_t)allprocAddress {
    TCKernel *kernel = TCKernel.shared;
    if (!kernel.ready) return 0;
    NSString *profile = kernel.profileIdentifier;
    if ([profile isEqualToString:@"iphone14,2-24A446"])
        return kA15Allproc + kernel.kernelSlide;
    if ([profile isEqualToString:@"iphone18,1-24A446-kaslr"])
        return kH18Allproc + kernel.kernelSlide;
    return 0;
}

- (NSString *)nameAtProc:(uint64_t)proc {
    char name[17] = {0};
    if (![TCKernel.shared readAddress:proc + kProcNameOffset
                               buffer:name size:sizeof(name) - 1])
        return @"";
    return [NSString stringWithUTF8String:name] ?: @"";
}

- (uid_t)uidForPID:(pid_t)pid {
    TCProcBSDInfo info = {0};
    int copied = proc_pidinfo(pid, TCProcPIDTBSDINFO, 0, &info,
                              (int)sizeof(info));
    if (copied == (int)sizeof(info) && info.pid == (uint32_t)pid)
        return info.uid;
    return (uid_t)-1;
}

- (NSArray<TCProcessInfo *> *)mobileProcesses {
    NSMutableArray<TCProcessInfo *> *out = [NSMutableArray array];
    TCKernel *kernel = TCKernel.shared;
    uint64_t head = self.allprocAddress;
    if (!kernel.ready || !head) return out;
    uint64_t proc = [kernel read64OrZero:head];
    for (unsigned i = 0; proc && i < 4096; ++i) {
        uint32_t pid = [kernel read32OrZero:proc + kProcPidOffset];
        if (pid > 1) {
            TCProcessInfo *info = [TCProcessInfo new];
            info.pid = (pid_t)pid;
            info.procAddress = proc;
            info.taskAddress = proc + kProcTaskOffset;
            info.name = [self nameAtProc:proc];
            info.uid = [self uidForPID:(pid_t)pid];
            if ([self isAllowedTarget:info]) [out addObject:info];
        }
        uint64_t next = [kernel read64OrZero:proc + kProcNextOffset];
        if (!next || next == proc) break;
        proc = next;
    }
    return out;
}

- (nullable TCProcessInfo *)processForPID:(pid_t)pid {
    TCKernel *kernel = TCKernel.shared;
    uint64_t head = self.allprocAddress;
    if (!kernel.ready || !head || pid <= 1) return nil;
    uint64_t proc = [kernel read64OrZero:head];
    for (unsigned i = 0; proc && i < 4096; ++i) {
        uint32_t found = [kernel read32OrZero:proc + kProcPidOffset];
        if ((pid_t)found == pid) {
            TCProcessInfo *info = [TCProcessInfo new];
            info.pid = pid;
            info.procAddress = proc;
            info.taskAddress = proc + kProcTaskOffset;
            info.name = [self nameAtProc:proc];
            info.uid = [self uidForPID:pid];
            return info;
        }
        uint64_t next = [kernel read64OrZero:proc + kProcNextOffset];
        if (!next || next == proc) break;
        proc = next;
    }
    return nil;
}

- (nullable TCProcessInfo *)processNamed:(NSString *)name {
    for (TCProcessInfo *info in [self mobileProcesses]) {
        if ([info.name isEqualToString:name]) return info;
    }
    return nil;
}

- (BOOL)isAllowedTarget:(TCProcessInfo *)process {
    if (!process || process.pid <= 1) return NO;
    static NSSet<NSString *> *forbidden;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        forbidden = [NSSet setWithArray:@[
            @"launchd", @"kernel_task", @"thermalmonitord", @"watchdogd",
            @"amfid", @"securityd", @"installd", @"backboardd"
        ]];
    });
    if ([forbidden containsObject:process.name]) return NO;
    // Root daemons are never TweakCore targets.
    if (process.uid != (uid_t)-1) return process.uid == 501;
    // If proc_pidinfo could not describe the process, only known mobile
    // front-end processes are admitted.
    return [process.name isEqualToString:@"SpringBoard"] ||
           [process.name isEqualToString:@"Preferences"];
}

@end
