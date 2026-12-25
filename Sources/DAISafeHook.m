#import "DAISafeHook.h"
#import <os/lock.h>
#import <string.h>

static NSMutableDictionary<NSString *, NSValue *> *gDAISafeOrigTable = nil;
static os_unfair_lock gDAISafeHookLock = OS_UNFAIR_LOCK_INIT;

static void DAISafeHookInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gDAISafeOrigTable = [NSMutableDictionary dictionary];
    });
}

/// Skip Objective-C type qualifiers like r, n, N, o, O, R, V
static const char *DAISkipQualifiers(const char *t) {
    if (!t) return "";
    while (*t == 'r' || *t == 'n' || *t == 'N' || *t == 'o' || *t == 'O' || *t == 'R' || *t == 'V') {
        t++;
    }
    return t;
}

static BOOL DAITypeMatchesCode(const char *actualRaw, char expected) {
    const char *t = DAISkipQualifiers(actualRaw);
    if (!t || t[0] == '\0') return NO;
    char c = t[0];
    switch (expected) {
        case 'v': return (c == 'v');
        case '@': return (c == '@' || c == '#');
        case 'B': return (c == 'B' || c == 'c' || c == 'C');
        case 'q': return (c == 'q' || c == 'Q' || c == 'i' || c == 'I' || c == 'l' || c == 'L' || c == 's' || c == 'S');
        case 'd': return (c == 'd');
        case 'f': return (c == 'f');
        case 'P': return (c == '{' && strstr(t, "CGPoint") != NULL);
        case 'R': return (c == '{' && strstr(t, "CGRect") != NULL);
        case 'p': return (c == '^');
        default: return NO;
    }
}

static BOOL DAIClassDirectlyOwnsSelector(Class cls, SEL sel, BOOL isClassMethod) {
    if (!cls || !sel) return NO;
    Class target = isClassMethod ? object_getClass(cls) : cls;
    if (!target) return NO;
    unsigned int count = 0;
    Method *list = class_copyMethodList(target, &count);
    BOOL owned = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(list[i]) == sel) {
            owned = YES;
            break;
        }
    }
    if (list) free(list);
    return owned;
}

static NSString *DAISafeHookKey(Class cls, SEL sel, BOOL isClassMethod) {
    return [NSString stringWithFormat:@"%@|%@|%d", NSStringFromClass(cls), NSStringFromSelector(sel), isClassMethod ? 1 : 0];
}

IMP _Nullable DAISafeSwizzle(Class _Nullable cls,
                             SEL _Nullable sel,
                             BOOL isClassMethod,
                             char expectedRet,
                             const char *expectedArgs,
                             IMP replacement) {
    if (!cls || !sel || !replacement || !expectedArgs) return NULL;
    DAISafeHookInitOnce();

    if (!DAIClassDirectlyOwnsSelector(cls, sel, isClassMethod)) return NULL;

    Method m = isClassMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel);
    if (!m) return NULL;

    size_t expArgCount = strlen(expectedArgs);
    unsigned int actualArgCount = method_getNumberOfArguments(m);
    if (actualArgCount != (unsigned int)(expArgCount + 2)) {
        return NULL;
    }

    char *retType = method_copyReturnType(m);
    BOOL retOK = DAITypeMatchesCode(retType, expectedRet);
    if (retType) free(retType);
    if (!retOK) return NULL;

    for (size_t i = 0; i < expArgCount; i++) {
        char *argType = method_copyArgumentType(m, (unsigned int)(i + 2));
        BOOL argOK = DAITypeMatchesCode(argType, expectedArgs[i]);
        if (argType) free(argType);
        if (!argOK) return NULL;
    }

    NSString *key = DAISafeHookKey(cls, sel, isClassMethod);
    IMP resultOrig = NULL;

    os_unfair_lock_lock(&gDAISafeHookLock);
    NSValue *existing = gDAISafeOrigTable[key];
    if (existing) {
        resultOrig = (IMP)[existing pointerValue];
    } else {
        // CRITICAL: Capture & store original IMP BEFORE publishing replacement via method_setImplementation!
        // This guarantees zero race window on background threads (e.g. TIMX IM sync threads).
        IMP currentImp = method_getImplementation(m);
        if (currentImp && currentImp != replacement) {
            gDAISafeOrigTable[key] = [NSValue valueWithPointer:currentImp];
            method_setImplementation(m, replacement);
            resultOrig = currentImp;
        }
    }
    os_unfair_lock_unlock(&gDAISafeHookLock);
    return resultOrig;
}

IMP _Nullable DAISafeOrigIMP(Class _Nullable cls, SEL _Nullable sel, BOOL isClassMethod) {
    if (!cls || !sel || !gDAISafeOrigTable) return NULL;
    IMP found = NULL;
    os_unfair_lock_lock(&gDAISafeHookLock);
    Class c = cls;
    while (c) {
        NSValue *v = gDAISafeOrigTable[DAISafeHookKey(c, sel, isClassMethod)];
        if (v) {
            found = (IMP)[v pointerValue];
            break;
        }
        c = class_getSuperclass(c);
    }
    os_unfair_lock_unlock(&gDAISafeHookLock);
    return found;
}
