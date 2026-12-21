#include <libpq-fe.h>

#include <array>
#include <charconv>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>

struct Operation {
    const char* title;
    const char* input;
    int minimum = 0;
    int maximum = 0;
};

constexpr std::array<Operation, 10> operations{{
    {"Реестр и статусы", ""},
    {"Действующие сертификаты", "Фрагмент имени"},
    {"Просроченные сертификаты и их замены", ""},
    {"История отзывов", ""},
    {"Скорое истечение", "Дней вперёд", 0, 3650},
    {"Сводка по владельцам", ""},
    {"Владельцы с несколькими сертификатами", "Минимум сертификатов", 2, 1000000},
    {"Пользователи без выданных сертификатов", ""},
    {"Рейтинг центров сертификации", "Число мест", 1, 1000},
    {"Сроки действия по назначениям", ""},
}};

using Queries = std::array<std::string, operations.size()>;
using Connection = std::unique_ptr<PGconn, decltype(&PQfinish)>;
using Result = std::unique_ptr<PGresult, decltype(&PQclear)>;

Queries loadQueries(const std::filesystem::path& path) {
    std::ifstream source(path);
    if (!source) throw std::runtime_error("Каталог запросов недоступен.");

    Queries queries;
    std::size_t section = 0;
    std::string line;
    while (std::getline(source, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.rfind("-- query ", 0) == 0) {
            ++section;
            const auto number = std::to_string(section);
            const auto marker = "-- query " + (section < 10 ? "0" + number : number);
            if (section > queries.size() || line != marker)
                throw std::runtime_error("Каталог запросов повреждён.");
        } else if (section != 0) {
            queries[section - 1] += line + '\n';
        }
    }

    for (const auto& query : queries) {
        if (query.find_first_not_of(" \t\r\n") == std::string::npos)
            throw std::runtime_error("Каталог запросов неполон.");
    }
    return queries;
}

int checkedInt(const std::string& value, int minimum, int maximum) {
    int number = 0;
    const auto* end = value.data() + value.size();
    const auto parsed = std::from_chars(value.data(), end, number);
    if (parsed.ec != std::errc{} || parsed.ptr != end ||
        number < minimum || number > maximum)
        throw std::invalid_argument("Целое число вне допустимого диапазона.");
    return number;
}

void validateDate(const std::string& date) {
    if (date.size() != 10 || date[4] != '-' || date[7] != '-')
        throw std::invalid_argument("Введите дату в формате ГГГГ-ММ-ДД.");
    const int year = checkedInt(date.substr(0, 4), 1, 9999);
    const int month = checkedInt(date.substr(5, 2), 1, 12);
    constexpr std::array<int, 12> days{31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    const bool leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    checkedInt(date.substr(8, 2), 1, days[month - 1] + (month == 2 && leap));
}

void printResult(const PGresult* result) {
    const int columns = PQnfields(result);
    const int rows = PQntuples(result);

    for (int column = 0; column < columns; ++column)
        std::cout << (column ? "\t" : "") << PQfname(result, column);
    std::cout << '\n';

    for (int row = 0; row < rows; ++row) {
        for (int column = 0; column < columns; ++column) {
            std::cout << (column ? "\t" : "");
            if (PQgetisnull(result, row, column)) {
                std::cout << "—";
                continue;
            }

            // Сохраняем одну строку вывода на запись и не печатаем управляющие байты.
            for (const unsigned char ch : std::string(PQgetvalue(result, row, column))) {
                if (ch < 32 || ch == 127) std::cout << ' ';
                else std::cout << static_cast<char>(ch);
            }
        }
        std::cout << '\n';
    }
    std::cout << "Строк: " << rows << '\n';
}

int main(int argc, char** argv) {
    try {
        if (argc == 1) {
            std::cout << "Использование: ./lr6 <номер> <ГГГГ-ММ-ДД> [параметр]\n";
            for (std::size_t index = 0; index < operations.size(); ++index) {
                const auto& operation = operations[index];
                std::cout << index + 1 << ". " << operation.title;
                if (*operation.input) std::cout << " — " << operation.input;
                if (operation.maximum)
                    std::cout << " (" << operation.minimum << "–" << operation.maximum << ')';
                std::cout << '\n';
            }
            return 0;
        }
        if (argc < 3 || argc > 4)
            throw std::invalid_argument("Укажите номер операции, дату и её параметр.");

        const int number = checkedInt(argv[1], 1, static_cast<int>(operations.size()));
        const auto& operation = operations[number - 1];
        const std::string date = argv[2];
        validateDate(date);
        const bool hasParameter = *operation.input != '\0';
        if ((!hasParameter && argc == 4) || (operation.maximum && argc != 4))
            throw std::invalid_argument("Проверьте параметры выбранной операции.");

        const std::string input = argc == 4 ? argv[3] : "";
        if (operation.maximum) checkedInt(input, operation.minimum, operation.maximum);

        const auto directory = std::filesystem::canonical("/proc/self/exe").parent_path();
        const auto queries = loadQueries(directory / "queries.sql");
        Connection connection(PQconnectdb("connect_timeout=5 client_encoding=UTF8"),
                              PQfinish);
        if (!connection || PQstatus(connection.get()) != CONNECTION_OK)
            throw std::runtime_error("Не удалось подключиться к PostgreSQL. Для учебной базы используйте ./demo.sh run <номер> <дата> [параметр].");

        const std::array<const char*, 2> values{date.c_str(), input.c_str()};
        Result result(PQexecParams(connection.get(), queries[number - 1].c_str(),
                                   hasParameter ? 2 : 1, nullptr, values.data(),
                                   nullptr, nullptr, 0), PQclear);
        if (!result || PQresultStatus(result.get()) != PGRES_TUPLES_OK)
            throw std::runtime_error("Операция в базе данных не выполнена.");

        printResult(result.get());
    } catch (const std::exception& error) {
        std::cerr << "Ошибка: " << error.what() << '\n';
        return 1;
    }
}
