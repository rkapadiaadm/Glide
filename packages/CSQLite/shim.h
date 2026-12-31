#ifndef GLIDE_CSQLITE_SHIM_H
#define GLIDE_CSQLITE_SHIM_H

#include <sqlite3.h>

static inline sqlite3_destructor_type glide_sqlite_transient(void) {
    return SQLITE_TRANSIENT;
}

#endif
