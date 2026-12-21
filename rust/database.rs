use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int, c_uint, c_void};
use std::ptr;

#[link(name = "pq")]
extern "C" {
    fn PQconnectdb(conninfo: *const c_char) -> *mut c_void;
    fn PQstatus(conn: *const c_void) -> c_int;
    fn PQfinish(conn: *mut c_void);
    fn PQexecParams(conn: *mut c_void, command: *const c_char,
                    count: c_int, types: *const c_uint,
                    values: *const *const c_char, lengths: *const c_int,
                    formats: *const c_int, result_format: c_int) -> *mut c_void;
    fn PQresultStatus(result: *const c_void) -> c_int;
    fn PQclear(result: *mut c_void);
    fn PQntuples(result: *const c_void) -> c_int;
    fn PQnfields(result: *const c_void) -> c_int;
    fn PQfname(result: *const c_void, column: c_int) -> *mut c_char;
    fn PQgetisnull(result: *const c_void, row: c_int, column: c_int) -> c_int;
    fn PQgetvalue(result: *const c_void, row: c_int, column: c_int) -> *mut c_char;
}

const CONNECTION_OK: c_int = 0;
const PGRES_TUPLES_OK: c_int = 2;

pub struct Connection(*mut c_void);
pub struct QueryResult(*mut c_void);

impl Connection {
    pub fn connect() -> Result<Self, String> {
        let options = CString::new("connect_timeout=5 client_encoding=UTF8").unwrap();
        let pointer = unsafe { PQconnectdb(options.as_ptr()) };
        let message = "Не удалось подключиться к PostgreSQL. Для учебной базы используйте ./demo.sh run-rust <номер> <дата> [параметр].";
        if pointer.is_null() {
            return Err(message.into());
        }
        let connection = Self(pointer);
        if unsafe { PQstatus(connection.0) } != CONNECTION_OK {
            return Err(message.into());
        }
        Ok(connection)
    }

    pub fn query(&self, sql: &str, values: &[&str]) -> Result<QueryResult, String> {
        let command = CString::new(sql).map_err(|_| "Некорректный SQL.")?;
        let parameters: Vec<CString> = values.iter()
            .map(|value| CString::new(*value))
            .collect::<Result<_, _>>()
            .map_err(|_| "Некорректный параметр.")?;
        let pointers: Vec<*const c_char> = parameters.iter()
            .map(|value| value.as_ptr()).collect();
        let pointer = unsafe {
            PQexecParams(self.0, command.as_ptr(), pointers.len() as c_int,
                         ptr::null(), pointers.as_ptr(), ptr::null(),
                         ptr::null(), 0)
        };
        if pointer.is_null() {
            return Err("Операция в базе данных не выполнена.".into());
        }
        let result = QueryResult(pointer);
        if unsafe { PQresultStatus(result.0) } != PGRES_TUPLES_OK {
            return Err("Операция в базе данных не выполнена.".into());
        }
        Ok(result)
    }
}

impl Drop for Connection {
    fn drop(&mut self) {
        unsafe { PQfinish(self.0) }
    }
}

impl QueryResult {
    pub fn print(&self) {
        let rows = unsafe { PQntuples(self.0) };
        let columns = unsafe { PQnfields(self.0) };
        let mut headers = Vec::new();
        for column in 0..columns {
            let name = unsafe { CStr::from_ptr(PQfname(self.0, column)) };
            headers.push(name.to_string_lossy().into_owned());
        }
        println!("{}", headers.join("\t"));
        for row in 0..rows {
            let mut fields = Vec::new();
            for column in 0..columns {
                if unsafe { PQgetisnull(self.0, row, column) } != 0 {
                    fields.push("—".to_string());
                } else {
                    let value = unsafe { CStr::from_ptr(PQgetvalue(self.0, row, column)) };
                    let cleaned: String = value.to_string_lossy().chars()
                        .map(|ch| if ch < ' ' || ch == '\u{7f}' { ' ' } else { ch })
                        .collect();
                    fields.push(cleaned);
                }
            }
            println!("{}", fields.join("\t"));
        }
        println!("Строк: {}", rows);
    }
}

impl Drop for QueryResult {
    fn drop(&mut self) {
        unsafe { PQclear(self.0) }
    }
}
