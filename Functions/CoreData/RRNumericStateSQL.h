#ifndef RRNumericStateSQL_h
#define RRNumericStateSQL_h
#include <sqlite3.h>
#include <stdint.h>
#include <string.h>
#include <math.h>

// Typed numeric schema shared by the standalone import and authority. No Core Data SQL.
enum { RRNumericInteger = 1, RRNumericFloat = 2 };
static inline int RRNumericKind(const char *key) {
    if (!key) return 0;
    if ((strncmp(key,"POS_",4)==0 && key[4]) || strcmp(key,"kOffsetMainList")==0) return RRNumericFloat;
    if ((strncmp(key,"IDX_",4)==0 && key[4]) || (strncmp(key,"UPDATE_",7)==0 && key[7])) return RRNumericInteger;
    return 0;
}
static inline int RRNumericSchema(sqlite3 *db) {
    return sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS numeric_state_v1 (key TEXT PRIMARY KEY NOT NULL, kind INTEGER NOT NULL CHECK(kind IN (1,2)), integer_value INTEGER, real_value REAL, CHECK((kind=1 AND typeof(integer_value)='integer' AND real_value IS NULL) OR (kind=2 AND integer_value IS NULL AND typeof(real_value)='real')));", NULL,NULL,NULL);
}
static inline int RRNumericPut(sqlite3 *db, const char *key, int kind, int64_t integerValue, double realValue) {
    if (!db || !key || !*key || (kind!=RRNumericInteger && kind!=RRNumericFloat) || (kind==RRNumericFloat && !isfinite(realValue))) return SQLITE_MISUSE;
    sqlite3_stmt *s=NULL;
    int rc=sqlite3_prepare_v2(db,"INSERT INTO numeric_state_v1(key,kind,integer_value,real_value) VALUES(?1,?2,?3,?4) ON CONFLICT(key) DO UPDATE SET kind=excluded.kind,integer_value=excluded.integer_value,real_value=excluded.real_value WHERE kind IS NOT excluded.kind OR integer_value IS NOT excluded.integer_value OR real_value IS NOT excluded.real_value",-1,&s,NULL);
    if(rc==SQLITE_OK) rc=sqlite3_bind_text(s,1,key,-1,SQLITE_TRANSIENT);
    if(rc==SQLITE_OK) rc=sqlite3_bind_int(s,2,kind);
    if(rc==SQLITE_OK) rc=kind==RRNumericInteger?sqlite3_bind_int64(s,3,integerValue):sqlite3_bind_null(s,3);
    if(rc==SQLITE_OK) rc=kind==RRNumericFloat?sqlite3_bind_double(s,4,realValue):sqlite3_bind_null(s,4);
    if(rc==SQLITE_OK) { int step=sqlite3_step(s); rc=step==SQLITE_DONE?SQLITE_OK:step; }
    int end=sqlite3_finalize(s); return rc==SQLITE_OK?end:rc;
}
static inline int RRNumericGet(sqlite3 *db,const char *key,int kind,int64_t *integerValue,double *realValue) {
    if(!db || !key) return SQLITE_MISUSE;
    sqlite3_stmt *s=NULL;
    int rc=sqlite3_prepare_v2(db,"SELECT kind,integer_value,real_value FROM numeric_state_v1 WHERE key=?1",-1,&s,NULL);
    if(rc==SQLITE_OK) rc=sqlite3_bind_text(s,1,key,-1,SQLITE_TRANSIENT);
    if(rc==SQLITE_OK) {
        int step=sqlite3_step(s);
        if(step==SQLITE_ROW) {
            if(sqlite3_column_int(s,0)!=kind) rc=SQLITE_MISMATCH;
            else if(kind==RRNumericInteger && sqlite3_column_type(s,1)==SQLITE_INTEGER && integerValue) { *integerValue=sqlite3_column_int64(s,1); rc=SQLITE_OK; }
            else if(kind==RRNumericFloat && sqlite3_column_type(s,2)==SQLITE_FLOAT && realValue && isfinite(sqlite3_column_double(s,2))) { *realValue=sqlite3_column_double(s,2); rc=SQLITE_OK; }
            else rc=SQLITE_MISMATCH;
        } else rc=step==SQLITE_DONE?SQLITE_NOTFOUND:step;
    }
    int end=sqlite3_finalize(s); return rc==SQLITE_OK?end:rc;
}
#endif
