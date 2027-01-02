// SPDX-License-Identifier: BSD-2-Clause
#import "MLPasswords.h"
#include <fcntl.h>
#include <unistd.h>
#include <gnutls/gnutls.h>
#include <gnutls/crypto.h>

// The file is a list of names and passwords; or, with a master password, one thing alone with this name, that cannot be
// of an account because it has no @: the key comes out of the master password with PBKDF2, and AES-256-GCM encrypts the
// list and tells if somebody touched it.
static NSString *const Locked = @"Locked";
enum { KeySize = 32, SaltSize = 16, NonceSize = 12, TagSize = 16, Rounds = 600000 };

@implementation MLPasswords {
    NSString *_file;
    NSMutableDictionary *_all;
    // What is in the file while it is closed.
    NSDictionary *_box;
    unsigned char _key[KeySize];
    NSData *_salt;
    unsigned _rounds;
}

- (instancetype)initWithFile:(NSString *)file {
    if ((self = [super init])) {
        _file = [file copy];
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:file];
        if (saved[Locked]) _box = [saved[Locked] isKindOfClass:[NSDictionary class]] ? saved[Locked] : @{};
        else {
            _all = [NSMutableDictionary dictionary];
            for (NSString *key in saved) if ([saved[key] isKindOfClass:[NSString class]]) _all[key] = saved[key];
        }
    }
    return self;
}

- (void)dealloc { gnutls_memset(_key, 0, KeySize); }

- (BOOL)isLocked { return _all == nil; }
- (BOOL)hasMaster { return _all == nil || _salt != nil; }

// The same letters can be written in two ways.
static BOOL KeyOf(NSString *master, NSData *salt, unsigned rounds, unsigned char *key) {
    NSData *words = [[master precomposedStringWithCanonicalMapping] dataUsingEncoding:NSUTF8StringEncoding];
    gnutls_datum_t w = { (unsigned char *)[words bytes], (unsigned)[words length] }, s = { (unsigned char *)[salt bytes], (unsigned)[salt length] };
    return [words length] && gnutls_pbkdf2(GNUTLS_MAC_SHA256, &w, &s, rounds, key, KeySize) >= 0;
}

// What is not secret is vouched for too.
static NSData *Around(NSData *salt, unsigned rounds) {
    NSMutableData *all = [[[NSString stringWithFormat:@"Mail passwords 1 %u ", rounds] dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
    [all appendData:salt];
    return all;
}

static NSData *Crypt(BOOL open, const unsigned char *key, NSData *nonce, NSData *around, NSData *data) {
    gnutls_aead_cipher_hd_t cipher;
    gnutls_datum_t k = { (unsigned char *)key, KeySize };
    if (gnutls_aead_cipher_init(&cipher, GNUTLS_CIPHER_AES_256_GCM, &k) < 0) return nil;
    size_t size = [data length] + TagSize;
    NSMutableData *out = [NSMutableData dataWithLength:size];
    int code = (open ? gnutls_aead_cipher_decrypt : gnutls_aead_cipher_encrypt)(cipher, [nonce bytes], [nonce length], [around bytes], [around length], TagSize,
        [data bytes], [data length], [out mutableBytes], &size);
    gnutls_aead_cipher_deinit(cipher);
    if (code < 0) return nil;
    [out setLength:size];
    return out;
}

static NSData *Chance(int size) {
    NSMutableData *data = [NSMutableData dataWithLength:size];
    return gnutls_rnd(GNUTLS_RND_KEY, [data mutableBytes], size) < 0 ? nil : data;
}

- (BOOL)unlockWith:(NSString *)master {
    if (_all) return [self isMaster:master];
    NSData *salt = _box[@"Salt"], *nonce = _box[@"Nonce"], *data = _box[@"Data"];
    for (id one in @[ salt ?: @"", nonce ?: @"", data ?: @"" ]) if (![one isKindOfClass:[NSData class]]) return NO;
    long long rounds = [_box[@"Rounds"] respondsToSelector:@selector(longLongValue)] ? [_box[@"Rounds"] longLongValue] : 0;
    // One that was touched could take years.
    if (rounds < 1 || rounds > 50000000 || [salt length] < 8 || [nonce length] != NonceSize || [data length] < TagSize) return NO;
    unsigned char key[KeySize];
    NSData *open = KeyOf(master, salt, (unsigned)rounds, key) ? Crypt(YES, key, nonce, Around(salt, (unsigned)rounds), data) : nil;
    NSDictionary *all = open ? [NSPropertyListSerialization propertyListWithData:open options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    BOOL good = [all isKindOfClass:[NSDictionary class]];
    if (good) memcpy(_key, key, KeySize), _salt = [salt copy], _rounds = (unsigned)rounds, _all = [all mutableCopy], _box = nil;
    gnutls_memset(key, 0, KeySize);
    return good;
}

- (BOOL)isMaster:(NSString *)master {
    if (_all && !_salt) return NO;
    if (!_all) return [self unlockWith:master];
    unsigned char key[KeySize];
    BOOL good = KeyOf(master, _salt, _rounds, key) && !gnutls_memcmp(key, _key, KeySize);
    gnutls_memset(key, 0, KeySize);
    return good;
}

- (BOOL)setMaster:(NSString *)master {
    if (!_all) return NO;
    unsigned char before[KeySize], key[KeySize] = { 0 };
    NSData *saltBefore = _salt, *salt = master ? Chance(SaltSize) : nil;
    unsigned roundsBefore = _rounds;
    if (master && (!salt || !KeyOf(master, salt, Rounds, key))) return NO;
    memcpy(before, _key, KeySize), memcpy(_key, key, KeySize);
    _salt = salt, _rounds = Rounds;
    BOOL good = [self _write:_all];
    if (!good) memcpy(_key, before, KeySize), _salt = saltBefore, _rounds = roundsBefore;
    gnutls_memset(before, 0, KeySize), gnutls_memset(key, 0, KeySize);
    return good;
}

- (NSString *)passwordFor:(NSString *)key { return _all[key]; }

- (BOOL)keep:(NSString *)password for:(NSString *)key {
    if (!_all) return NO;
    if (password == _all[key] || [password isEqualToString:_all[key]]) return YES;
    NSMutableDictionary *all = [_all mutableCopy];
    if (password) all[key] = password; else [all removeObjectForKey:key];
    if (![self _write:all]) return NO;
    _all = all;
    return YES;
}

- (void)keepOnly:(NSArray *)keys {
    NSMutableDictionary *all = [_all mutableCopy];
    for (NSString *key in [_all allKeys]) if (![keys containsObject:key]) [all removeObjectForKey:key];
    if (_all && [all count] != [_all count] && [self _write:all]) _all = all;
}

- (BOOL)forgetAll {
    if (unlink([_file fileSystemRepresentation]) && errno != ENOENT) return NO;
    gnutls_memset(_key, 0, KeySize);
    _all = [NSMutableDictionary dictionary], _salt = nil, _box = nil;
    return YES;
}

- (BOOL)_write:(NSDictionary *)all {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:all format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];
    if (_salt) {
        // Never the same twice with the same key.
        NSData *nonce = Chance(NonceSize), *closed = nonce && data ? Crypt(NO, _key, nonce, Around(_salt, _rounds), data) : nil;
        data = closed ? [NSPropertyListSerialization dataFromPropertyList:@{ Locked : @{ @"Salt" : _salt, @"Rounds" : @(_rounds), @"Nonce" : nonce, @"Data" : closed } }
            format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL] : nil;
    }
    if (!data) return NO;
    NSString *new = [_file stringByAppendingString:@".new"];
    // It is never, not even for a moment, readable by others; and the one of before stays until this one is whole in the disk.
    unlink([new fileSystemRepresentation]);
    int f = open([new fileSystemRepresentation], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    BOOL good = f >= 0 && write(f, [data bytes], [data length]) == (ssize_t)[data length] && !fsync(f);
    if (f >= 0) close(f);
    if (good && !rename([new fileSystemRepresentation], [_file fileSystemRepresentation])) return YES;
    unlink([new fileSystemRepresentation]);
    return NO;
}
@end
