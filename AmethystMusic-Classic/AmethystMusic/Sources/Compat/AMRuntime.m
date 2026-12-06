// AMRuntime.m — the pieces of the Objective-C / blocks runtime that iOS 2–4 lack.
//
// Compiled WITHOUT ARC (build_ipa.sh passes -fno-objc-arc for this file) and only into device
// builds (AM_CLASSIC_RUNTIME=1). It defines, inside the app binary:
//
//  * the ARC entry points (objc_retain, objc_storeWeak, objc_autoreleasePoolPush, …): libobjc has
//    them from iOS 5. On iOS 5+ every call is forwarded to libobjc, so ARC's return-value
//    handshake and weak references behave exactly as the system does it. Below iOS 5 they are
//    implemented here with plain retain/release messages and a side table for weak references.
//  * objc_setAssociatedObject / objc_getAssociatedObject (iOS 3.1+), same idea.
//  * the blocks runtime (iOS 4+): _Block_copy, _Block_release, _Block_object_assign/dispose and the
//    three block classes. The build aliases _NSConcreteStackBlock/GlobalBlock/MallocBlock to the
//    classes below, so every block literal in the app is a real Objective-C object even where the
//    system has no blocks support. On iOS 4+ the copy/release calls go to libSystem's runtime.
//
// Zeroing weak references and associated objects need to know when an object dies: below iOS 5 /
// 3.1 the first use installs a hook on -[NSObject dealloc] that clears both side tables.

#if AM_CLASSIC_RUNTIME

#if __has_feature(objc_arc)
#error AMRuntime.m must be compiled with -fno-objc-arc
#endif

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <libkern/OSAtomic.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#pragma mark - System lookup

static void *AMImage(const char *path) {
    void *h = dlopen(path, RTLD_LAZY | RTLD_NOLOAD);
    return h ? h : dlopen(path, RTLD_LAZY);
}

/// Looks `name` up in libobjc only: RTLD_DEFAULT would find this file's own definitions first.
static void *AMObjcSym(const char *name) {
    static void *h;
    if (!h) h = AMImage("/usr/lib/libobjc.A.dylib");
    return h ? dlsym(h, name) : NULL;
}

/// Looks `name` up in libSystem (and the libraries it re-exports).
void *AMSystemSym(const char *name) {
    static void *h;
    if (!h) h = AMImage("/usr/lib/libSystem.B.dylib");
    return h ? dlsym(h, name) : NULL;
}

/// Test hook: AM_FORCE_OWN_RUNTIME=1 makes every shim use its own implementation.
static BOOL AMForceOwn(void) {
    static int v = -1;
    if (v < 0) { const char *e = getenv("AM_FORCE_OWN_RUNTIME"); v = (e && e[0] == '1') ? 1 : 0; }
    return v == 1;
}

#pragma mark - Dealloc hook (weak references + associated objects below iOS 5 / 3.1)

static pthread_mutex_t gTableLock = PTHREAD_MUTEX_INITIALIZER;
static CFMutableDictionaryRef gWeakTable;   // object -> AMWeakList *
static CFMutableDictionaryRef gAssocTable;  // object -> CFMutableDictionaryRef (key -> AMAssocValue *)
static IMP gOriginalDealloc;

typedef struct { id **slots; unsigned count, capacity; } AMWeakList;  // addresses of the weak variables
typedef struct { id value; uintptr_t policy; } AMAssocValue;

static void AMReleaseAssocValue(AMAssocValue *v) {
    if (!v) return;
    if (v->policy != OBJC_ASSOCIATION_ASSIGN) [v->value release];
    free(v);
}

static void AMClearAssocDict(CFMutableDictionaryRef dict) {
    if (!dict) return;
    CFIndex n = CFDictionaryGetCount(dict);
    if (n > 0) {
        const void **values = malloc(sizeof(void *) * n);
        CFDictionaryGetKeysAndValues(dict, NULL, values);
        for (CFIndex i = 0; i < n; i++) AMReleaseAssocValue((AMAssocValue *)values[i]);
        free(values);
    }
    CFRelease(dict);
}

static void AMHookedDealloc(id self, SEL _cmd) {
    CFMutableDictionaryRef assoc = NULL;
    pthread_mutex_lock(&gTableLock);
    if (gWeakTable) {
        AMWeakList *list = (AMWeakList *)CFDictionaryGetValue(gWeakTable, self);
        if (list) {
            for (unsigned i = 0; i < list->count; i++) if (*list->slots[i] == self) *list->slots[i] = nil;
            free(list->slots);
            free(list);
            CFDictionaryRemoveValue(gWeakTable, self);
        }
    }
    if (gAssocTable) {
        assoc = (CFMutableDictionaryRef)CFDictionaryGetValue(gAssocTable, self);
        if (assoc) { CFRetain(assoc); CFDictionaryRemoveValue(gAssocTable, self); CFRelease(assoc); }
    }
    pthread_mutex_unlock(&gTableLock);
    // Values are released outside the lock: their own dealloc comes back through here.
    AMClearAssocDict(assoc);
    ((void (*)(id, SEL))gOriginalDealloc)(self, _cmd);
}

/// Call with gTableLock held.
static void AMInstallDeallocHookLocked(void) {
    if (gOriginalDealloc) return;
    Method m = class_getInstanceMethod([NSObject class], @selector(dealloc));
    gOriginalDealloc = method_setImplementation(m, (IMP)AMHookedDealloc);
}

static CFMutableDictionaryRef AMPointerDictionary(void) {
    // Raw pointer keys and values: no retain, no -hash/-isEqual: messages.
    return CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
}

#pragma mark - ARC entry points

typedef id (*AMIdFn)(id);
typedef void (*AMVoidIdFn)(id);

#define AM_SYS(type, var, name) \
    static type var; static int var##_state; \
    if (!var##_state) { var = AMForceOwn() ? NULL : (type)AMObjcSym(name); var##_state = 1; }

id objc_retain(id obj) {
    AM_SYS(AMIdFn, sys, "objc_retain");
    if (sys) return sys(obj);
    return [obj retain];
}

void objc_release(id obj) {
    AM_SYS(AMVoidIdFn, sys, "objc_release");
    if (sys) { sys(obj); return; }
    [obj release];
}

id objc_autorelease(id obj) {
    AM_SYS(AMIdFn, sys, "objc_autorelease");
    if (sys) return sys(obj);
    return [obj autorelease];
}

id objc_retainAutorelease(id obj) {
    AM_SYS(AMIdFn, sys, "objc_retainAutorelease");
    if (sys) return sys(obj);
    return [[obj retain] autorelease];
}

id objc_retainAutoreleasedReturnValue(id obj) {
    AM_SYS(AMIdFn, sys, "objc_retainAutoreleasedReturnValue");
    if (sys) return sys(obj);
    return [obj retain];
}

id objc_unsafeClaimAutoreleasedReturnValue(id obj) {
    AM_SYS(AMIdFn, sys, "objc_unsafeClaimAutoreleasedReturnValue");
    if (sys) return sys(obj);
    return obj;
}

id objc_autoreleaseReturnValue(id obj) {
    AM_SYS(AMIdFn, sys, "objc_autoreleaseReturnValue");
    if (sys) return sys(obj);
    return [obj autorelease];
}

id objc_retainAutoreleaseReturnValue(id obj) {
    AM_SYS(AMIdFn, sys, "objc_retainAutoreleaseReturnValue");
    if (sys) return sys(obj);
    return [[obj retain] autorelease];
}

void objc_storeStrong(id *location, id obj) {
    typedef void (*Fn)(id *, id);
    AM_SYS(Fn, sys, "objc_storeStrong");
    if (sys) { sys(location, obj); return; }
    id prev = *location;
    if (obj == prev) return;
    [obj retain];
    *location = obj;
    [prev release];
}

id objc_retainBlock(id block) {
    AM_SYS(AMIdFn, sys, "objc_retainBlock");
    if (sys) return sys(block);
    extern void *_Block_copy(const void *);
    return (id)_Block_copy(block);
}

void *objc_autoreleasePoolPush(void) {
    typedef void *(*Fn)(void);
    AM_SYS(Fn, sys, "objc_autoreleasePoolPush");
    if (sys) return sys();
    return [[NSAutoreleasePool alloc] init];
}

void objc_autoreleasePoolPop(void *pool) {
    typedef void (*Fn)(void *);
    AM_SYS(Fn, sys, "objc_autoreleasePoolPop");
    if (sys) { sys(pool); return; }
    [(NSAutoreleasePool *)pool drain];
}

#pragma mark Weak references

static void AMWeakUnregisterLocked(id obj, id *slot) {
    if (!obj || !gWeakTable) return;
    AMWeakList *list = (AMWeakList *)CFDictionaryGetValue(gWeakTable, obj);
    if (!list) return;
    for (unsigned i = 0; i < list->count; i++) {
        if (list->slots[i] == slot) {
            list->slots[i] = list->slots[--list->count];
            break;
        }
    }
    if (list->count == 0) {
        free(list->slots);
        free(list);
        CFDictionaryRemoveValue(gWeakTable, obj);
    }
}

static void AMWeakRegisterLocked(id obj, id *slot) {
    if (!gWeakTable) gWeakTable = AMPointerDictionary();
    AMInstallDeallocHookLocked();
    AMWeakList *list = (AMWeakList *)CFDictionaryGetValue(gWeakTable, obj);
    if (!list) {
        list = calloc(1, sizeof(AMWeakList));
        CFDictionarySetValue(gWeakTable, obj, list);
    }
    if (list->count == list->capacity) {
        list->capacity = list->capacity ? list->capacity * 2 : 4;
        list->slots = realloc(list->slots, sizeof(id *) * list->capacity);
    }
    list->slots[list->count++] = slot;
}

id objc_storeWeak(id *location, id obj) {
    typedef id (*Fn)(id *, id);
    AM_SYS(Fn, sys, "objc_storeWeak");
    if (sys) return sys(location, obj);
    pthread_mutex_lock(&gTableLock);
    id old = *location;
    if (old != obj) {
        AMWeakUnregisterLocked(old, location);
        if (obj) AMWeakRegisterLocked(obj, location);
        *location = obj;
    }
    pthread_mutex_unlock(&gTableLock);
    return obj;
}

id objc_initWeak(id *location, id obj) {
    typedef id (*Fn)(id *, id);
    AM_SYS(Fn, sys, "objc_initWeak");
    if (sys) return sys(location, obj);
    *location = nil;
    return objc_storeWeak(location, obj);
}

id objc_loadWeakRetained(id *location) {
    typedef id (*Fn)(id *);
    AM_SYS(Fn, sys, "objc_loadWeakRetained");
    if (sys) return sys(location);
    pthread_mutex_lock(&gTableLock);
    id obj = [*location retain];
    pthread_mutex_unlock(&gTableLock);
    return obj;
}

id objc_loadWeak(id *location) {
    typedef id (*Fn)(id *);
    AM_SYS(Fn, sys, "objc_loadWeak");
    if (sys) return sys(location);
    return [objc_loadWeakRetained(location) autorelease];
}

void objc_destroyWeak(id *location) {
    typedef void (*Fn)(id *);
    AM_SYS(Fn, sys, "objc_destroyWeak");
    if (sys) { sys(location); return; }
    objc_storeWeak(location, nil);
}

void objc_copyWeak(id *to, id *from) {
    typedef void (*Fn)(id *, id *);
    AM_SYS(Fn, sys, "objc_copyWeak");
    if (sys) { sys(to, from); return; }
    id obj = objc_loadWeakRetained(from);
    objc_initWeak(to, obj);
    [obj release];
}

void objc_moveWeak(id *to, id *from) {
    typedef void (*Fn)(id *, id *);
    AM_SYS(Fn, sys, "objc_moveWeak");
    if (sys) { sys(to, from); return; }
    objc_copyWeak(to, from);
    objc_destroyWeak(from);
}

#pragma mark - Associated objects (iOS 3.1+ in libobjc)

void AMSetAssociatedObject(id object, const void *key, id value, objc_AssociationPolicy policy) {
    typedef void (*Fn)(id, const void *, id, objc_AssociationPolicy);
    AM_SYS(Fn, sys, "objc_setAssociatedObject");
    if (sys) { sys(object, key, value, policy); return; }
    if (!object) return;
    AMAssocValue *nv = NULL;
    if (value) {
        nv = malloc(sizeof(AMAssocValue));
        nv->policy = policy;
        switch (policy) {
            case OBJC_ASSOCIATION_ASSIGN: nv->value = value; break;
            case OBJC_ASSOCIATION_COPY:
            case OBJC_ASSOCIATION_COPY_NONATOMIC: nv->value = [value copy]; break;
            default: nv->value = [value retain]; break;
        }
    }
    AMAssocValue *old = NULL;
    pthread_mutex_lock(&gTableLock);
    if (!gAssocTable) gAssocTable = AMPointerDictionary();
    AMInstallDeallocHookLocked();
    CFMutableDictionaryRef dict = (CFMutableDictionaryRef)CFDictionaryGetValue(gAssocTable, object);
    if (!dict && nv) {
        dict = AMPointerDictionary(); // owned by gAssocTable (raw pointer); freed in AMHookedDealloc
        CFDictionarySetValue(gAssocTable, object, dict);
    }
    if (dict) {
        old = (AMAssocValue *)CFDictionaryGetValue(dict, key);
        if (nv) CFDictionarySetValue(dict, key, nv); else CFDictionaryRemoveValue(dict, key);
    }
    pthread_mutex_unlock(&gTableLock);
    AMReleaseAssocValue(old);
}

id AMGetAssociatedObject(id object, const void *key) {
    typedef id (*Fn)(id, const void *);
    AM_SYS(Fn, sys, "objc_getAssociatedObject");
    if (sys) return sys(object, key);
    if (!object) return nil;
    id result = nil;
    pthread_mutex_lock(&gTableLock);
    CFMutableDictionaryRef dict = gAssocTable ? (CFMutableDictionaryRef)CFDictionaryGetValue(gAssocTable, object) : NULL;
    AMAssocValue *v = dict ? (AMAssocValue *)CFDictionaryGetValue(dict, key) : NULL;
    if (v) result = [[v->value retain] autorelease];
    pthread_mutex_unlock(&gTableLock);
    return result;
}

#pragma mark - Blocks runtime

enum {
    AMBlockDeallocating = 0x0001,
    AMBlockRefcountMask = 0xfffe,
    AMBlockNeedsFree = (1 << 24),
    AMBlockHasCopyDispose = (1 << 25),
    AMBlockIsGlobal = (1 << 28),
};
enum {
    AMByrefLayoutExtended = (1 << 28),
    AMByrefHasCopyDispose = (1 << 25),
    AMByrefNeedsFree = (1 << 24),
};
enum {
    AMFieldIsObject = 3,
    AMFieldIsBlock = 7,
    AMFieldIsByref = 8,
    AMFieldIsWeak = 16,
    AMByrefCaller = 128,
};

struct AMBlockDescriptor {
    unsigned long reserved;
    unsigned long size;
    void (*copy)(void *dst, const void *src); // only with AMBlockHasCopyDispose
    void (*dispose)(const void *);
};

struct AMBlockLayout {
    void *isa;
    volatile int32_t flags;
    int32_t reserved;
    void (*invoke)(void *, ...);
    struct AMBlockDescriptor *descriptor;
};

struct AMByref {
    void *isa;
    struct AMByref *forwarding;
    volatile int32_t flags;
    uint32_t size;
    // with AMByrefHasCopyDispose:
    void (*keep)(struct AMByref *dst, struct AMByref *src);
    void (*destroy)(struct AMByref *);
    // with AMByrefLayoutExtended:
    const char *layout;
};

extern void *_NSConcreteMallocBlock[32];

static void AMLatchingIncrement(volatile int32_t *where) {
    for (;;) {
        int32_t old = *where;
        if ((old & AMBlockRefcountMask) == AMBlockRefcountMask) return;
        if (OSAtomicCompareAndSwap32Barrier(old, old + 2, where)) return;
    }
}

/// YES when the count reached zero (the caller frees).
static BOOL AMLatchingDecrement(volatile int32_t *where) {
    for (;;) {
        int32_t old = *where;
        if ((old & AMBlockRefcountMask) == AMBlockRefcountMask) return NO; // latched: immortal
        if ((old & AMBlockRefcountMask) == 0) return NO;                   // underflow
        int32_t next = old - 2;
        BOOL last = NO;
        if ((old & (AMBlockRefcountMask | AMBlockDeallocating)) == 2) { next = old - 1; last = YES; }
        if (OSAtomicCompareAndSwap32Barrier(old, next, where)) return last;
    }
}

typedef void *(*AMCopyFn)(const void *);
typedef void (*AMReleaseFn)(const void *);
typedef void (*AMAssignFn)(void *, const void *, const int);
typedef void (*AMDisposeFn)(const void *, const int);

/// libSystem's blocks runtime (iOS 4+). Resolved once.
static AMCopyFn gSysCopy;
static AMReleaseFn gSysRelease;
static AMAssignFn gSysAssign;
static AMDisposeFn gSysDispose;
static int gBlocksResolved;

static void AMResolveBlocks(void) {
    if (gBlocksResolved) return;
    if (!AMForceOwn()) {
        gSysCopy = (AMCopyFn)AMSystemSym("_Block_copy");
        gSysRelease = (AMReleaseFn)AMSystemSym("_Block_release");
        gSysAssign = (AMAssignFn)AMSystemSym("_Block_object_assign");
        gSysDispose = (AMDisposeFn)AMSystemSym("_Block_object_dispose");
        if (!gSysCopy || !gSysRelease || !gSysAssign || !gSysDispose) gSysCopy = NULL;
    }
    gBlocksResolved = 1;
}

void *_Block_copy(const void *arg) {
    AMResolveBlocks();
    if (gSysCopy) return gSysCopy(arg);
    if (!arg) return NULL;
    struct AMBlockLayout *a = (struct AMBlockLayout *)arg;
    if (a->flags & AMBlockNeedsFree) { AMLatchingIncrement(&a->flags); return a; }
    if (a->flags & AMBlockIsGlobal) return a;
    struct AMBlockLayout *r = malloc(a->descriptor->size);
    if (!r) return NULL;
    memmove(r, a, a->descriptor->size);
    r->flags &= ~(AMBlockRefcountMask | AMBlockDeallocating);
    r->flags |= AMBlockNeedsFree | 2;
    r->isa = _NSConcreteMallocBlock;
    if (a->flags & AMBlockHasCopyDispose) a->descriptor->copy(r, a);
    return r;
}

void _Block_release(const void *arg) {
    AMResolveBlocks();
    if (gSysCopy) { gSysRelease(arg); return; }
    struct AMBlockLayout *a = (struct AMBlockLayout *)arg;
    if (!a || (a->flags & AMBlockIsGlobal) || !(a->flags & AMBlockNeedsFree)) return;
    if (AMLatchingDecrement(&a->flags)) {
        if (a->flags & AMBlockHasCopyDispose) a->descriptor->dispose(a);
        free(a);
    }
}

static struct AMByref *AMByrefCopy(const void *arg) {
    struct AMByref *src = (struct AMByref *)arg;
    if ((src->forwarding->flags & AMBlockRefcountMask) == 0) {
        struct AMByref *copy = malloc(src->size);
        copy->isa = NULL;
        // Two references: the stack frame's and the block's.
        copy->flags = src->flags | AMByrefNeedsFree | 4;
        copy->forwarding = copy;
        src->forwarding = copy;
        copy->size = src->size;
        if (src->flags & AMByrefHasCopyDispose) {
            copy->keep = src->keep;
            copy->destroy = src->destroy;
            if (src->flags & AMByrefLayoutExtended) copy->layout = src->layout;
            src->keep(copy, src);
        } else {
            size_t header = offsetof(struct AMByref, keep);
            memmove((char *)copy + header, (char *)src + header, src->size - header);
        }
    } else if ((src->forwarding->flags & AMByrefNeedsFree) == AMByrefNeedsFree) {
        AMLatchingIncrement(&src->forwarding->flags);
    }
    return src->forwarding;
}

static void AMByrefRelease(const void *arg) {
    struct AMByref *byref = ((struct AMByref *)arg)->forwarding;
    if (!(byref->flags & AMByrefNeedsFree)) return;
    if (AMLatchingDecrement(&byref->flags)) {
        if (byref->flags & AMByrefHasCopyDispose) byref->destroy(byref);
        free(byref);
    }
}

void _Block_object_assign(void *destAddr, const void *object, const int flags) {
    AMResolveBlocks();
    if (gSysCopy) { gSysAssign(destAddr, object, flags); return; }
    const void **dest = (const void **)destAddr;
    switch (flags & (AMFieldIsObject | AMFieldIsBlock | AMFieldIsByref | AMFieldIsWeak | AMByrefCaller)) {
        case AMFieldIsObject:
            [(id)object retain];
            *dest = object;
            break;
        case AMFieldIsBlock:
            *dest = _Block_copy(object);
            break;
        case AMFieldIsByref | AMFieldIsWeak:
        case AMFieldIsByref:
            *dest = AMByrefCopy(object);
            break;
        default: // AMByrefCaller variants: __block variables of object type, copied bitwise
            *dest = object;
            break;
    }
}

void _Block_object_dispose(const void *object, const int flags) {
    AMResolveBlocks();
    if (gSysCopy) { gSysDispose(object, flags); return; }
    switch (flags & (AMFieldIsObject | AMFieldIsBlock | AMFieldIsByref | AMFieldIsWeak | AMByrefCaller)) {
        case AMFieldIsByref | AMFieldIsWeak:
        case AMFieldIsByref:
            AMByrefRelease(object);
            break;
        case AMFieldIsBlock:
            _Block_release(object);
            break;
        case AMFieldIsObject:
            [(id)object release];
            break;
        default:
            break;
    }
}

#pragma mark Block classes
// build_ipa.sh aliases _NSConcreteStackBlock → _OBJC_CLASS_$___AMStackBlock (same for Global and
// Malloc), so the isa the compiler puts in every block literal is one of these classes.

@interface __AMBlock : NSObject
@end
@implementation __AMBlock
- (id)copyWithZone:(NSZone *)zone { return [self copy]; }
- (BOOL)isNSBlock { return YES; }
@end

@interface __AMStackBlock : __AMBlock
@end
@implementation __AMStackBlock
- (id)copy { return (id)_Block_copy(self); }
- (id)retain { return self; }
- (oneway void)release {}
- (id)autorelease { return self; }
- (NSUInteger)retainCount { return 1; }
@end

@interface __AMGlobalBlock : __AMBlock
@end
@implementation __AMGlobalBlock
- (id)copy { return self; }
- (id)retain { return self; }
- (oneway void)release {}
- (id)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
@end

@interface __AMMallocBlock : __AMBlock
@end
@implementation __AMMallocBlock
- (id)copy { return (id)_Block_copy(self); }
- (id)retain { return (id)_Block_copy(self); }
- (oneway void)release { _Block_release(self); }
- (NSUInteger)retainCount { return (((struct AMBlockLayout *)self)->flags & AMBlockRefcountMask) / 2; }
@end

#endif // AM_CLASSIC_RUNTIME
