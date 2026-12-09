#ifndef RRColdRestoreSQLite_h
#define RRColdRestoreSQLite_h

#include <sqlite3.h>
#include <sys/stat.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>

// The caller owns both files and guarantees a cold, single-process launch.
// The replacement is a separately verified, standalone copy on the same volume.
// SQLite must close the old store itself. A failed check never unlinks a sidecar.
static inline int RRColdSwapClosedSQLite(const char *live, const char *replacement)
{
    struct stat st;
    if (!live || !replacement || !strcmp(live,replacement) ||
        lstat(live,&st) || !S_ISREG(st.st_mode) ||
        lstat(replacement,&st) || !S_ISREG(st.st_mode)) return SQLITE_CANTOPEN;
    sqlite3 *db = NULL;
    sqlite3_stmt *stmt = NULL;
    int rc = sqlite3_open_v2(live,&db,SQLITE_OPEN_READWRITE,NULL);
    if (rc == SQLITE_OK) rc = sqlite3_prepare_v2(db,"PRAGMA journal_mode=DELETE",-1,&stmt,NULL);
    if (rc == SQLITE_OK) {
        int step = sqlite3_step(stmt);
        const unsigned char *mode = step == SQLITE_ROW ? sqlite3_column_text(stmt,0) : NULL;
        if (!mode || sqlite3_stricmp((const char *)mode,"delete")) rc = SQLITE_BUSY;
    }
    if (stmt) {
        int end = sqlite3_finalize(stmt);
        if (rc == SQLITE_OK) rc = end;
    }
    // Also reject an active reader/writer when the database was already in DELETE mode.
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"BEGIN EXCLUSIVE; COMMIT;",NULL,NULL,NULL);
    int closed = db ? sqlite3_close(db) : SQLITE_OK;
    if (rc != SQLITE_OK || closed != SQLITE_OK) return rc != SQLITE_OK ? rc : closed;
    size_t n = strlen(live);
    if (n > (size_t)-1 - 9) return SQLITE_TOOBIG;
    char *path = malloc(n+9);
    if (!path) return SQLITE_NOMEM;
    memcpy(path,live,n);
    const char *suffixes[] = {"-wal","-shm","-journal"};
    for (unsigned i=0; i<sizeof(suffixes)/sizeof(suffixes[0]); ++i) {
        strcpy(path+n,suffixes[i]);
        if (lstat(path,&st)==0 || errno!=ENOENT) { free(path); return SQLITE_BUSY; }
    }
    free(path);
    int fd = open(replacement,O_RDONLY);
    if (fd < 0) return SQLITE_CANTOPEN;
    int synced = fsync(fd);
    int closeResult = close(fd);
    if (synced || closeResult) return SQLITE_IOERR_FSYNC;
    return rename(replacement,live)==0 ? SQLITE_OK : SQLITE_IOERR;
}
#endif
