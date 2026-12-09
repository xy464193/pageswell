#ifndef RRLegacyNumericImport_h
#define RRLegacyNumericImport_h
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>
#include <limits.h>

// Read-only subset of the unencrypted MMKV 1.0.24 format. No SDK or AES code.
// The caller must establish that the source is an unencrypted default store;
// metadata versions 1/2 do not themselves indicate whether it is encrypted.
#define RRLegacyMaxBytes (64u * 1024u * 1024u)
static inline uint32_t RRLegacyLE32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static inline uint32_t RRLegacyCRC(const uint8_t *p, size_t n) {
    uint32_t crc=UINT32_MAX;
    for(size_t i=0;i<n;i++) {
        crc^=p[i];
        for(int j=0;j<8;j++) crc=(crc>>1)^((crc&1)?UINT32_C(0xedb88320):0);
    }
    return crc^UINT32_MAX;
}
static inline int RRLegacyVarint(const uint8_t **cursor,const uint8_t *end,uint64_t *value) {
    uint64_t result=0;
    for(unsigned i=0;i<10;i++) {
        if(*cursor==end) return 0;
        uint8_t byte=*(*cursor)++;
        if(i==9 && byte>1) return 0;
        result|=(uint64_t)(byte&127)<<(7*i);
        if(!(byte&128)) {
            if(i && byte==0) return 0;
            *value=result; return 1;
        }
    }
    return 0;
}
typedef int (*RRLegacyRecord)(void *,const uint8_t *,size_t,const uint8_t *,size_t);
// Record values are raw typed payloads. A zero-length value is a tombstone.
// The callback must stage all records; no publication until this returns true.
static inline int RRLegacyRead(const uint8_t *file,size_t size,const uint8_t *meta,size_t metaSize,RRLegacyRecord record,void *context) {
    if(!file || !meta || !record || size<4 || size>RRLegacyMaxBytes || metaSize<28 || metaSize>RRLegacyMaxBytes) return 0;
    uint32_t version=RRLegacyLE32(meta+4), used=RRLegacyLE32(file);
    if((version!=1 && version!=2) || used>size-4 || RRLegacyCRC(file+4,used)!=RRLegacyLE32(meta)) return 0;
    if(!used) return 1;
    const uint8_t *p=file+4,*end=p+used;
    uint64_t root=0;
    // Initial compacted dictionary length; append records may extend beyond it.
    if(!RRLegacyVarint(&p,end,&root) || root>(uint64_t)(end-p)) return 0;
    while(p<end) {
        uint64_t keyLength=0,valueLength=0;
        if(!RRLegacyVarint(&p,end,&keyLength) || !keyLength || keyLength>INT32_MAX || keyLength>(uint64_t)(end-p)) return 0;
        const uint8_t *key=p; p+=(size_t)keyLength;
        if(!RRLegacyVarint(&p,end,&valueLength) || valueLength>INT32_MAX || valueLength>(uint64_t)(end-p)) return 0;
        const uint8_t *value=p; p+=(size_t)valueLength;
        if(!record(context,key,(size_t)keyLength,value,(size_t)valueLength)) return 0;
    }
    return 1;
}
static inline int RRLegacyInteger(const uint8_t *p,size_t n,int64_t *value) {
    if(!p || !n || n>10 || !value) return 0;
    const uint8_t *end=p+n; uint64_t bits=0;
    if(!RRLegacyVarint(&p,end,&bits) || p!=end) return 0;
    // Interpret two's-complement varint without implementation-defined unsigned conversion.
    *value=bits<=INT64_MAX?(int64_t)bits:-1-(int64_t)(UINT64_MAX-bits);
    return 1;
}
static inline int RRLegacyFloat(const uint8_t *p,size_t n,double *value) {
    if(!p || n!=4 || !value || sizeof(float)!=4) return 0;
    uint32_t bits=RRLegacyLE32(p); float f=0;
    memcpy(&f,&bits,sizeof(f));
    if(!isfinite(f)) return 0;
    *value=f; return 1;
}
#endif
