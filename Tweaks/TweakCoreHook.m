#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <limits.h>
#import <signal.h>
#import <spawn.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

extern char **environ;

static char gHookRoot[PATH_MAX];
static NSMutableSet<NSString *> *gLoadedHookPaths;
static NSDate *gLastHookConfigDate;
static NSString *TCHookRoot(void);

static void TCHookLog(NSString *message) {
    if (!message.length) return;
    NSString *line = [NSString stringWithFormat:@"[%ld] %@\n",
        (long)time(NULL), message];
    NSString *logPath = [TCHookRoot() stringByAppendingPathComponent:
        @"Logs/springboard.log"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:[logPath stringByDeletingLastPathComponent]
  withIntermediateDirectories:YES attributes:nil error:nil];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:logPath];
    if (!handle) {
        [fm createFileAtPath:logPath contents:nil attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:logPath];
    }
    if (handle) {
        @try {
            [handle seekToEndOfFile];
            [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (__unused NSException *exception) {
        }
        [handle closeFile];
    }
    NSLog(@"[TweakCoreHook] %@", message);
}

static void TCHookRootInit(void) {
    if (gHookRoot[0]) return;
    const char *env = getenv("TWEAKCORE_ROOT");
    if (env && env[0]) {
        strlcpy(gHookRoot, env, sizeof(gHookRoot));
        return;
    }
    Dl_info info = {0};
    if (dladdr((const void *)&TCHookRootInit, &info) && info.dli_fname) {
        NSString *path = [NSString stringWithUTF8String:info.dli_fname];
        NSString *shims = [path stringByDeletingLastPathComponent];
        if ([shims.lastPathComponent isEqualToString:@"Shims"]) {
            strlcpy(gHookRoot, [shims stringByDeletingLastPathComponent]
                .fileSystemRepresentation, sizeof(gHookRoot));
            return;
        }
    }
    strlcpy(gHookRoot, "/var/mobile/TweakCore", sizeof(gHookRoot));
}

static NSString *TCHookRoot(void) {
    TCHookRootInit();
    return [NSString stringWithUTF8String:gHookRoot] ?: @"/var/mobile/TweakCore";
}

static NSString *TCBundleIDForExecutable(NSString *executable) {
    NSString *infoPath = [[executable stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    return [info[@"CFBundleIdentifier"] isKindOfClass:NSString.class]
        ? info[@"CFBundleIdentifier"] : nil;
}

static BOOL TCIsMobileSpawnTarget(NSString *executable) {
    if (!executable.length) return NO;
    NSString *name = executable.lastPathComponent ?: @"";
    if ([name isEqualToString:@"launchd"] ||
        [name isEqualToString:@"thermalmonitord"] ||
        [name isEqualToString:@"amfid"] ||
        [name isEqualToString:@"watchdogd"]) return NO;
    if ([name isEqualToString:@"SpringBoard"] ||
        [name isEqualToString:@"Preferences"]) return YES;
    if ([executable hasPrefix:@"/System/"] || [executable hasPrefix:@"/usr/"])
        return NO;
    return [executable containsString:@"/Applications/"] ||
           [executable containsString:@"/Bundle/Application/"] ||
           [executable containsString:@"/Containers/Bundle/"];
}

static NSString *TCInjectionListForExecutable(NSString *executable) {
    NSString *root = TCHookRoot();
    NSArray *registry = [NSArray arrayWithContentsOfFile:
        [root stringByAppendingPathComponent:@"Config/tweaks.plist"]];
    NSString *safePath = [root stringByAppendingPathComponent:@"Config/safe-mode.plist"];
    NSDictionary *safe = [NSDictionary dictionaryWithContentsOfFile:safePath];
    if ([safe[@"*"] boolValue]) return nil;
    NSString *processName = executable.lastPathComponent;
    NSString *bundleID = TCBundleIDForExecutable(executable);
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    [list addObject:[root stringByAppendingPathComponent:@"Shims/TweakCorePathShim.dylib"]];
    [list addObject:[root stringByAppendingPathComponent:@"Shims/TweakCoreCompat.dylib"]];
    for (NSDictionary *entry in registry) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        if (![entry[@"enabled"] boolValue]) continue;
        NSDictionary *filter = entry[@"filter"];
        BOOL allow = YES;
        if ([filter isKindOfClass:NSDictionary.class] && filter.count) {
            allow = NO;
            NSArray *execs = filter[@"Executables"];
            if ([execs isKindOfClass:NSArray.class] &&
                [execs containsObject:processName]) allow = YES;
            NSArray *bundles = filter[@"Bundles"];
            if (!allow && [bundles isKindOfClass:NSArray.class] && bundleID &&
                [bundles containsObject:bundleID]) allow = YES;
        }
        NSString *dylib = entry[@"path"];
        if (allow && [dylib isKindOfClass:NSString.class] &&
            [NSFileManager.defaultManager fileExistsAtPath:dylib]) {
            [list addObject:dylib];
        }
    }
    return [list componentsJoinedByString:@":"];
}

static BOOL TCHookFilterAllows(NSDictionary *filter, NSString *processName,
                               NSString *bundleID) {
    if (![filter isKindOfClass:NSDictionary.class] || filter.count == 0)
        return YES;
    NSArray *execs = filter[@"Executables"];
    if ([execs isKindOfClass:NSArray.class] && processName &&
        [execs containsObject:processName]) return YES;
    NSArray *bundles = filter[@"Bundles"];
    if ([bundles isKindOfClass:NSArray.class] && bundleID &&
        [bundles containsObject:bundleID]) return YES;
    return NO;
}

static void TCHookLoadNewTweaks(NSString *executable) {
    if (!gLoadedHookPaths) gLoadedHookPaths = [NSMutableSet set];
    NSString *root = TCHookRoot();
    NSString *processName = executable.lastPathComponent ?: @"";
    NSString *bundleID = TCBundleIDForExecutable(executable);
    NSArray *registry = [NSArray arrayWithContentsOfFile:
        [root stringByAppendingPathComponent:@"Config/tweaks.plist"]];
    if (![registry isKindOfClass:NSArray.class]) return;
    @synchronized (gLoadedHookPaths) {
        for (NSDictionary *entry in registry) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            if (![entry[@"enabled"] boolValue]) continue;
            if (!TCHookFilterAllows(entry[@"filter"], processName, bundleID))
                continue;
            NSString *dylib = entry[@"path"];
            if (![dylib isKindOfClass:NSString.class] || !dylib.length) continue;
            if ([gLoadedHookPaths containsObject:dylib]) continue;
            if (![NSFileManager.defaultManager fileExistsAtPath:dylib]) continue;
            void *handle = dlopen(dylib.UTF8String, RTLD_NOW | RTLD_GLOBAL);
            [gLoadedHookPaths addObject:dylib];
            if (handle) {
                TCHookLog([NSString stringWithFormat:@"Loaded %@",
                    dylib.lastPathComponent]);
            } else {
                const char *reason = dlerror();
                TCHookLog([NSString stringWithFormat:@"Failed %@: %s",
                    dylib.lastPathComponent, reason ?: "unknown error"]);
            }
        }
    }
}

static void TCHookStartSpringBoardMonitor(void) {
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    dispatch_source_t timer = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    uint64_t interval = 800ull * NSEC_PER_MSEC;
    dispatch_source_set_timer(timer,
        dispatch_time(DISPATCH_TIME_NOW, interval), interval,
        200ull * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        NSString *root = TCHookRoot();
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *request = [root stringByAppendingPathComponent:
            @"Runtime/respring.request"];
        if ([fm fileExistsAtPath:request]) {
            [fm removeItemAtPath:request error:nil];
            TCHookLog(@"Respring request received");
            kill(getpid(), SIGKILL);
            return;
        }
        NSString *configPath = [root stringByAppendingPathComponent:
            @"Config/tweaks.plist"];
        NSDictionary *attrs = [fm attributesOfItemAtPath:configPath error:nil];
        NSDate *modified = attrs[NSFileModificationDate];
        if (!modified || (gLastHookConfigDate &&
            [modified isEqualToDate:gLastHookConfigDate])) return;
        gLastHookConfigDate = modified;
        NSString *executable = [NSProcessInfo.processInfo.arguments firstObject]
            ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            TCHookLoadNewTweaks(executable);
        });
    });
    dispatch_resume(timer);
}

static int tc_posix_spawn(pid_t *pid, const char *path,
                          const posix_spawn_file_actions_t *actions,
                          const posix_spawnattr_t *attr,
                          char *const argv[], char *const envp[]) {
    static int (*orig)(pid_t *, const char *,
        const posix_spawn_file_actions_t *, const posix_spawnattr_t *,
        char *const[], char *const[]) = NULL;
    if (!orig) orig = dlsym(RTLD_NEXT, "posix_spawn");
    if (!orig) return ENOSYS;
    NSString *executable = path ? [NSString stringWithUTF8String:path] : @"";
    if (!TCIsMobileSpawnTarget(executable))
        return orig(pid, path, actions, attr, argv, envp);

    NSString *insert = TCInjectionListForExecutable(executable);
    if (!insert.length)
        return orig(pid, path, actions, attr, argv, envp);

    NSMutableArray<NSString *> *envList = [NSMutableArray array];
    NSString *existingInsert = nil;
    if (envp) {
        for (char **p = envp; *p; ++p) {
            NSString *item = [NSString stringWithUTF8String:*p] ?: @"";
            if ([item hasPrefix:@"DYLD_INSERT_LIBRARIES="]) {
                existingInsert = [item substringFromIndex:22];
            } else if (![item hasPrefix:@"TWEAKCORE_ROOT="]) {
                [envList addObject:item];
            }
        }
    }
    if (existingInsert.length) insert = [insert stringByAppendingFormat:@":%@", existingInsert];
    [envList addObject:[@"DYLD_INSERT_LIBRARIES=" stringByAppendingString:insert]];
    [envList addObject:[@"TWEAKCORE_ROOT=" stringByAppendingString:TCHookRoot()]];
    char **newEnv = calloc(envList.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < envList.count; ++i)
        newEnv[i] = strdup(envList[i].UTF8String);
    int rc = orig(pid, path, actions, attr, argv, newEnv);
    for (NSUInteger i = 0; i < envList.count; ++i) free(newEnv[i]);
    free(newEnv);
    return rc;
}

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} _tc_spawn_interpose __attribute__((section("__DATA,__interpose"))) = {
    {(const void *)tc_posix_spawn, (const void *)posix_spawn},
};

__attribute__((constructor)) static void TCHookInit(void) {
    TCHookRootInit();
    if (!gLoadedHookPaths) gLoadedHookPaths = [NSMutableSet set];
    NSString *executable = [NSProcessInfo.processInfo.arguments firstObject]
        ?: @"";
    if (!TCIsMobileSpawnTarget(executable)) return;
    NSString *inject = TCInjectionListForExecutable(executable);
    if (inject.length) {
        for (NSString *dylib in [inject componentsSeparatedByString:@":"]) {
            if ([dylib isEqualToString:executable]) continue;
            void *handle = dlopen(dylib.UTF8String, RTLD_NOW | RTLD_GLOBAL);
            [gLoadedHookPaths addObject:dylib];
            if (!handle) {
                const char *reason = dlerror();
                TCHookLog([NSString stringWithFormat:@"Failed %@: %s",
                    dylib.lastPathComponent, reason ?: "unknown error"]);
            }
        }
    }
    if ([executable.lastPathComponent isEqualToString:@"SpringBoard"]) {
        TCHookStartSpringBoardMonitor();
    }
}
