#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TCDebPackage : NSObject
@property (nonatomic, copy) NSString *packageID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *packageDescription;
@property (nonatomic, copy) NSString *architecture;
@property (nonatomic, copy) NSString *section;
@property (nonatomic, copy) NSString *depiction;
@property (nonatomic, copy) NSString *filename;
@property (nonatomic, copy) NSString *repoURL;
@property (nonatomic, copy) NSString *repoName;
@property (nonatomic) BOOL nativeTweakCore;
@property (nonatomic) BOOL paid;
@property (nonatomic, copy, nullable) NSString *localPath;
@property (nonatomic, strong) NSArray<NSString *> *tweakPaths;
@end

FOUNDATION_EXPORT NSData * _Nullable TCGunzipData(NSData *data, NSError **error);
FOUNDATION_EXPORT NSArray<TCDebPackage *> *TCParsePackagesIndex(NSData *data, NSString *repoURL, NSString *repoName);

@interface TCDeb : NSObject
+ (instancetype)shared;
- (nullable TCDebPackage *)inspectDebAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)installDebAtPath:(NSString *)path
               logBlock:(void (^ _Nullable)(NSString *line))logBlock
                  error:(NSError **)error;
- (NSArray<TCDebPackage *> *)installedPackages;
- (BOOL)uninstallPackageWithID:(NSString *)packageID error:(NSError **)error;
- (NSArray<NSDictionary *> *)registeredTweaks;
- (BOOL)setTweak:(NSString *)path enabled:(BOOL)enabled;
- (nullable TCDebPackage *)tcInspect:(NSString *)path;
- (BOOL)tcInstall:(NSString *)path;
- (BOOL)tcUninstall:(NSString *)packageID;
@property (nonatomic, readonly, copy) NSString *lastSimpleError;
@end

NS_ASSUME_NONNULL_END
