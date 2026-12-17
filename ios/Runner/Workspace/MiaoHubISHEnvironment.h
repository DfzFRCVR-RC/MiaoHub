#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// iSH kernel/exec.c limits each argv/envp string block to 32 guest 4 KiB pages.
extern const NSUInteger MiaoHubISHEnvironmentMaxBytes;

typedef NS_ENUM(NSInteger, MiaoHubISHEnvironmentError) {
    MiaoHubISHEnvironmentErrorNone,
    MiaoHubISHEnvironmentErrorInvalidEntry,
    MiaoHubISHEnvironmentErrorTooLarge,
};

/// Encodes all UTF-8 NAME=value entries, including their NUL terminators and
/// the final empty entry required by do_execve. Never returns a partial block.
NSData * _Nullable MiaoHubISHEncodeEnvironment(
    NSDictionary<NSString *, NSString *> *environment,
    MiaoHubISHEnvironmentError *error);

NSString *MiaoHubISHEnvironmentErrorMessage(MiaoHubISHEnvironmentError error);

NS_ASSUME_NONNULL_END
