#ifndef RRNumericAuthoritySQL_h
#define RRNumericAuthoritySQL_h
#include "RRNumericStateSQL.h"

// This marker distinguishes a complete import from an ordinary partial mirror.
// It is a local lifecycle record, not authentication of an untrusted database.
static inline int RRNumericAuthoritySeal(sqlite3 *db, int64_t count) {
    if (!db || count < 0 || sqlite3_get_autocommit(db)) return SQLITE_MISUSE;
    int rc = sqlite3_exec(db,"CREATE TABLE numeric_authority_v1 (id INTEGER PRIMARY KEY CHECK(id=1), state INTEGER NOT NULL CHECK(state IN (1,2)), imported_count INTEGER NOT NULL CHECK(imported_count>=0));",NULL,NULL,NULL);
    sqlite3_stmt *s = NULL;
    if (rc == SQLITE_OK) rc = sqlite3_prepare_v2(db,"INSERT INTO numeric_authority_v1 VALUES(1,1,?1)",-1,&s,NULL);
    if (rc == SQLITE_OK) rc = sqlite3_bind_int64(s,1,count);
    if (rc == SQLITE_OK) rc = sqlite3_step(s)==SQLITE_DONE ? SQLITE_OK : SQLITE_ERROR;
    int end = sqlite3_finalize(s);
    return rc == SQLITE_OK ? end : rc;
}
static inline int RRNumericAuthorityCheckText(sqlite3 *db,const char *sql,const char *expected) {
    sqlite3_stmt *s = NULL;
    int rc = sqlite3_prepare_v2(db,sql,-1,&s,NULL);
    if (rc == SQLITE_OK) {
        int step = sqlite3_step(s);
        const unsigned char *text = step == SQLITE_ROW ? sqlite3_column_text(s,0) : NULL;
        if (!text || strcmp((const char *)text,expected) || sqlite3_step(s)!=SQLITE_DONE) rc = SQLITE_CORRUPT;
    }
    int end = sqlite3_finalize(s);
    return rc == SQLITE_OK ? end : rc;
}
static inline int RRNumericAuthorityCheck(sqlite3 *db,int requiredState) {
    if (!db || (requiredState!=1 && requiredState!=2)) return SQLITE_MISUSE;
    int rc = RRNumericAuthorityCheckText(db,"PRAGMA journal_mode","delete");
    if (rc == SQLITE_OK) rc = RRNumericAuthorityCheckText(db,"PRAGMA integrity_check","ok");
    sqlite3_stmt *s = NULL;
    int64_t imported = -1;
    if (rc == SQLITE_OK) rc = sqlite3_prepare_v2(db,"SELECT id,state,imported_count FROM numeric_authority_v1",-1,&s,NULL);
    if (rc == SQLITE_OK) {
        if (sqlite3_step(s)!=SQLITE_ROW || sqlite3_column_int(s,0)!=1 || sqlite3_column_int(s,1)!=requiredState || sqlite3_column_type(s,2)!=SQLITE_INTEGER) rc = SQLITE_MISMATCH;
        else { imported=sqlite3_column_int64(s,2); if(imported<0 || sqlite3_step(s)!=SQLITE_DONE) rc=SQLITE_MISMATCH; }
    }
    int end = sqlite3_finalize(s); s=NULL;
    if (rc == SQLITE_OK) rc = end;
    if (rc == SQLITE_OK) rc = sqlite3_prepare_v2(db,"SELECT count(*),coalesce(sum(CASE WHEN typeof(key)='text' AND length(key)=64 AND key NOT GLOB '*[^0-9a-f]*' AND ((kind=1 AND typeof(integer_value)='integer' AND real_value IS NULL) OR (kind=2 AND integer_value IS NULL AND typeof(real_value)='real' AND abs(real_value)<=3.4028234663852886e38)) THEN 0 ELSE 1 END),0) FROM numeric_state_v1",-1,&s,NULL);
    if (rc == SQLITE_OK && (sqlite3_step(s)!=SQLITE_ROW || sqlite3_column_int64(s,1)!=0 || (requiredState==1 && sqlite3_column_int64(s,0)!=imported))) rc=SQLITE_MISMATCH;
    end = sqlite3_finalize(s);
    return rc == SQLITE_OK ? end : rc;
}
static inline int RRNumericAuthorityActivate(sqlite3 *db) {
    if (!db || !sqlite3_get_autocommit(db)) return SQLITE_MISUSE;
    int rc = sqlite3_exec(db,"BEGIN IMMEDIATE",NULL,NULL,NULL);
    if (rc != SQLITE_OK) return rc;
    rc = RRNumericAuthorityCheck(db,1);
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"UPDATE numeric_authority_v1 SET state=2 WHERE id=1 AND state=1",NULL,NULL,NULL);
    if (rc == SQLITE_OK && sqlite3_changes(db)!=1) rc=SQLITE_MISMATCH;
    if (rc == SQLITE_OK) rc = sqlite3_exec(db,"COMMIT",NULL,NULL,NULL);
    if (rc != SQLITE_OK) sqlite3_exec(db,"ROLLBACK",NULL,NULL,NULL);
    return rc;
}
#endif
