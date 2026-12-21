mod database;

use database::Connection;
use std::env;
use std::fs;
use std::path::Path;
use std::process::ExitCode;

struct Operation {
    title: &'static str,
    input: &'static str,
    range: Option<(i32, i32)>,
}

const OPERATIONS: [Operation; 10] = [
    Operation { title: "Реестр и статусы", input: "", range: None },
    Operation { title: "Действующие сертификаты", input: "Фрагмент имени", range: None },
    Operation { title: "Просроченные сертификаты и их замены", input: "", range: None },
    Operation { title: "История отзывов", input: "", range: None },
    Operation { title: "Скорое истечение", input: "Дней вперёд", range: Some((0, 3650)) },
    Operation { title: "Сводка по владельцам", input: "", range: None },
    Operation { title: "Владельцы с несколькими сертификатами", input: "Минимум сертификатов", range: Some((2, 1000000)) },
    Operation { title: "Пользователи без выданных сертификатов", input: "", range: None },
    Operation { title: "Рейтинг центров сертификации", input: "Число мест", range: Some((1, 1000)) },
    Operation { title: "Сроки действия по назначениям", input: "", range: None },
];

fn checked_int(value: &str, min: i32, max: i32) -> Result<i32, String> {
    let digits = value.strip_prefix('-').unwrap_or(value);
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err("Целое число вне допустимого диапазона.".into());
    }
    let number = value.parse::<i32>()
        .map_err(|_| "Целое число вне допустимого диапазона.")?;
    if number < min || number > max {
        return Err("Целое число вне допустимого диапазона.".into());
    }
    Ok(number)
}

fn validate_date(date: &str) -> Result<(), String> {
    let bytes = date.as_bytes();
    if bytes.len() != 10 || bytes[4] != b'-' || bytes[7] != b'-'
        || !bytes.iter().enumerate().all(|(index, byte)| {
            index == 4 || index == 7 || byte.is_ascii_digit()
        }) {
        return Err("Введите дату в формате ГГГГ-ММ-ДД.".into());
    }
    let year = checked_int(&date[0..4], 1, 9999)?;
    let month = checked_int(&date[5..7], 1, 12)?;
    let days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let maximum = days[(month - 1) as usize] + if month == 2 && leap { 1 } else { 0 };
    checked_int(&date[8..10], 1, maximum)?;
    Ok(())
}

fn load_queries(path: &Path) -> Result<Vec<String>, String> {
    let source = fs::read_to_string(path)
        .map_err(|_| "Каталог запросов недоступен.")?;
    let mut queries: Vec<String> = Vec::new();
    for line in source.lines() {
        if line.starts_with("-- query ") {
            let number = queries.len() + 1;
            if number > OPERATIONS.len() || line != format!("-- query {:02}", number) {
                return Err("Каталог запросов повреждён.".into());
            }
            queries.push(String::new());
        } else if let Some(query) = queries.last_mut() {
            query.push_str(line);
            query.push('\n');
        }
    }
    if queries.len() != OPERATIONS.len() || queries.iter().any(|query| query.trim().is_empty()) {
        return Err("Каталог запросов неполон.".into());
    }
    Ok(queries)
}

fn menu() {
    println!("Использование: ./lr6_rust <номер> <ГГГГ-ММ-ДД> [параметр]");
    for (index, operation) in OPERATIONS.iter().enumerate() {
        print!("{}. {}", index + 1, operation.title);
        if !operation.input.is_empty() {
            print!(" — {}", operation.input);
        }
        if let Some((min, max)) = operation.range {
            print!(" ({}–{})", min, max);
        }
        println!();
    }
}

fn run() -> Result<(), String> {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        menu();
        return Ok(());
    }
    if args.len() < 2 || args.len() > 3 {
        return Err("Укажите номер операции, дату и её параметр.".into());
    }
    let number = checked_int(&args[0], 1, OPERATIONS.len() as i32)? as usize;
    let operation = &OPERATIONS[number - 1];
    let date = args[1].as_str();
    validate_date(date)?;
    let has_parameter = !operation.input.is_empty();
    if (!has_parameter && args.len() == 3) || (operation.range.is_some() && args.len() != 3) {
        return Err("Проверьте параметры выбранной операции.".into());
    }
    let input = args.get(2).map(String::as_str).unwrap_or("");
    if let Some((min, max)) = operation.range {
        checked_int(input, min, max)?;
    }
    let executable = env::current_exe().map_err(|_| "Не удалось определить путь к программе.")?;
    let directory = executable.parent().ok_or("Каталог программы недоступен.")?;
    let queries = load_queries(&directory.join("queries.sql"))?;
    let connection = Connection::connect()?;
    let values = [date, input];
    let result = connection.query(&queries[number - 1], &values[..if has_parameter { 2 } else { 1 }])?;
    result.print();
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Ошибка: {}", error);
            ExitCode::FAILURE
        }
    }
}
