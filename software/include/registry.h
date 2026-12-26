#ifndef TINYOS_REGISTRY_H
#define TINYOS_REGISTRY_H

#include "abi.h"

typedef void (*Entry)(unsigned);
enum { REPORT = 1, EXCLUSIVE = 2, INTERNAL = 4, MULTIPLE = 8 };
typedef struct {
    const char *name;
    Entry entry;
    unsigned max_arg, default_arg;
    unsigned char devices, flags;
} AppDescriptor;
extern const AppDescriptor registry[TASK_TYPES];

typedef struct {
    unsigned char abi, devices;
    char name[NAME_BYTES];
} LiveMeta;
_Static_assert(sizeof(LiveMeta) == 16, "AP02 metadata size");
typedef struct {
    LiveMeta meta;
    unsigned bytes, data_bytes, crc;
} Image;
extern Image images[NBANK];
extern unsigned active_bank;
extern volatile unsigned loading;
static inline int is_live(unsigned kind) { return kind - APP < NBANK; }
static inline unsigned bank_offset(unsigned i)
{
    return (unsigned)registry[APP+i].entry - APP_PC;
}
static inline unsigned bank_size(unsigned i) { return i ? 1024 : 2048; }
static inline const char *task_name(unsigned kind)
{
    return is_live(kind) ? images[kind-APP].meta.name : registry[kind].name;
}
static inline unsigned task_devices(unsigned kind)
{
    return is_live(kind) ? images[kind-APP].meta.devices : registry[kind].devices;
}

#endif
