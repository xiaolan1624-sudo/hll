#import <Foundation/Foundation.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

/// Strict ARM64 ABI-safe method swizzler:
/// Verifies direct class ownership, exact argument count, return type, and EVERY argument type
/// against runtime `method_getTypeEncoding` before calling `method_setImplementation`.
///
/// Type code legend for expectedRet / expectedArgs:
///   'v' = void
///   '@' = Objective-C object / block / Class
///   'B' = BOOL / char (B, c, C)
///   'q' = integer (q, Q, i, I, l, L, s, S)
///   'd' = double
///   'f' = float
///   'P' = CGPoint struct ({CGPoint=...})
///   'p' = pointer (^)
///
/// Returns original IMP on success, or NULL if class/method is absent or ABI signature does not match.
FOUNDATION_EXPORT IMP _Nullable DAISafeSwizzle(Class _Nullable cls,
                                               SEL _Nullable sel,
                                               BOOL isClassMethod,
                                               char expectedRet,
                                               const char *expectedArgs,
                                               IMP replacement);

FOUNDATION_EXPORT IMP _Nullable DAISafeSwizzleAllowInherited(Class _Nullable cls,
                                                             SEL _Nullable sel,
                                                             BOOL isClassMethod,
                                                             char expectedRet,
                                                             const char *expectedArgs,
                                                             IMP replacement);

/// Look up original IMP previously saved by DAISafeSwizzle (walks superclasses cleanly).
FOUNDATION_EXPORT IMP _Nullable DAISafeOrigIMP(Class _Nullable cls, SEL _Nullable sel, BOOL isClassMethod);

NS_ASSUME_NONNULL_END
