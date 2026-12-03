#ifndef CMACSCAN_H
#define CMACSCAN_H
#include <stdint.h>
#include <stddef.h>
#include <sys/stat.h>
typedef struct { char *name; int kind; int error; int64_t logical, allocated; uint64_t inode; uint32_t links, mode; } MSItem;
typedef struct { MSItem *items; size_t count, capacity; int error, fallback; } MSList;
// kind: 1 regular, 2 directory, 3 excluded mount, 0 ignored/error
MSList ms_list(const char *path, uint64_t device, int force_posix);
typedef int (*MSCancel)(void *context);
MSList ms_list_cancel(const char *path, uint64_t device, int force_posix, MSCancel cancel, void *context);
void ms_free(MSList *list);
int ms_detect_type(const char *path);
// expected is the caller's original regular-file snapshot; NULL is allowed.
int ms_detect_type_checked(const char *path, const struct stat *expected);
int64_t ms_private_size(const char *path);
int ms_is_apfs(const char *path);
int64_t ms_accounted_size(const char *path, int64_t allocated);
uint64_t ms_device(const char *path);
#endif
