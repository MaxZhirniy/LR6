-- query 01
SELECT c.serial_number AS "Номер", u.full_name AS "Владелец",
       i.name AS "УЦ", p.name AS "Назначение", c.expires_on AS "Истекает",
       CASE WHEN c.issued_on > $1::date THEN 'Ещё не выдан'
            WHEN r.revoked_on <= $1::date THEN 'Отозван'
            WHEN c.expires_on < $1::date THEN 'Просрочен'
            ELSE 'Действует' END AS "Статус"
FROM registry.certificates c
JOIN registry.users u ON u.id = c.user_id
JOIN registry.issuers i ON i.id = c.issuer_id
JOIN registry.purposes p ON p.id = c.purpose_id
LEFT JOIN registry.revocations r ON r.certificate_id = c.id
ORDER BY c.serial_number;

-- query 02
WITH active AS (
    SELECT c.*, count(*) OVER (PARTITION BY user_id, purpose_id) AS concurrent_count
    FROM registry.certificates c
    WHERE $1::date BETWEEN c.issued_on AND c.expires_on
      AND NOT EXISTS (
          SELECT FROM registry.revocations r
          WHERE r.certificate_id = c.id AND r.revoked_on <= $1::date
      )
)
SELECT a.serial_number AS "Номер", u.full_name AS "Владелец",
       p.name AS "Назначение", a.concurrent_count AS "Действует по назначению"
FROM active a
JOIN registry.users u ON u.id = a.user_id
JOIN registry.purposes p ON p.id = a.purpose_id
WHERE strpos(lower(u.full_name), lower($2::text)) > 0 OR $2::text = ''
ORDER BY u.full_name, a.serial_number;

-- query 03
SELECT c.serial_number AS "Номер", u.full_name AS "Владелец",
       $1::date - c.expires_on AS "Дней после окончания",
       CASE WHEN replacement.serial_number IS NULL THEN 'Нет'
            ELSE replacement.serial_number END AS "Действующая замена"
FROM registry.certificates c
JOIN registry.users u ON u.id = c.user_id
LEFT JOIN LATERAL (
    SELECT n.serial_number
    FROM registry.certificates n
    WHERE n.user_id = c.user_id AND n.purpose_id = c.purpose_id
      AND n.issued_on > c.issued_on
      AND $1::date BETWEEN n.issued_on AND n.expires_on
      AND NOT EXISTS (
          SELECT FROM registry.revocations r
          WHERE r.certificate_id = n.id AND r.revoked_on <= $1::date
      )
    ORDER BY n.issued_on DESC, n.id DESC
    LIMIT 1
) replacement ON true
WHERE c.expires_on < $1::date
  AND NOT EXISTS (
      SELECT FROM registry.revocations r
      WHERE r.certificate_id = c.id AND r.revoked_on <= $1::date
  )
ORDER BY c.expires_on, c.serial_number;

-- query 04
SELECT c.serial_number AS "Номер", i.name AS "УЦ", r.revoked_on AS "Дата",
       r.reason AS "Причина", r.revoked_on - c.issued_on AS "Дней до отзыва",
       count(*) OVER (PARTITION BY c.issuer_id ORDER BY r.revoked_on, c.id)
           AS "Отзывов нарастающим итогом"
FROM registry.revocations r
JOIN registry.certificates c ON c.id = r.certificate_id
JOIN registry.issuers i ON i.id = c.issuer_id
WHERE r.revoked_on <= $1::date AND c.issued_on <= $1::date
ORDER BY i.name, r.revoked_on, c.id;

-- query 05
SELECT c.serial_number AS "Номер", u.full_name AS "Владелец",
       c.expires_on AS "Истекает", c.expires_on - $1::date AS "Дней осталось",
       dense_rank() OVER (ORDER BY c.expires_on) AS "Приоритет"
FROM registry.certificates c
JOIN registry.users u ON u.id = c.user_id
WHERE c.issued_on <= $1::date
  AND c.expires_on BETWEEN $1::date AND $1::date + $2::integer
  AND NOT EXISTS (
      SELECT FROM registry.revocations r
      WHERE r.certificate_id = c.id AND r.revoked_on <= $1::date
  )
ORDER BY c.expires_on, c.serial_number;

-- query 06
SELECT u.full_name AS "Владелец", count(c.id) AS "Выдано",
       count(*) FILTER (WHERE c.expires_on >= $1::date
                         AND r.certificate_id IS NULL) AS "Действует",
       count(r.certificate_id) AS "Отозвано",
       count(*) FILTER (WHERE c.expires_on < $1::date
                         AND r.certificate_id IS NULL) AS "Просрочено"
FROM registry.users u
LEFT JOIN registry.certificates c ON c.user_id = u.id AND c.issued_on <= $1::date
LEFT JOIN registry.revocations r ON r.certificate_id = c.id AND r.revoked_on <= $1::date
GROUP BY u.id
ORDER BY count(c.id) DESC, u.id;

-- query 07
SELECT u.full_name AS "Владелец", count(*) AS "Выдано",
       count(DISTINCT c.issuer_id) AS "Разных УЦ",
       string_agg(DISTINCT p.name, ', ' ORDER BY p.name) AS "Назначения"
FROM registry.certificates c
JOIN registry.users u ON u.id = c.user_id
JOIN registry.purposes p ON p.id = c.purpose_id
WHERE c.issued_on <= $1::date
GROUP BY u.id
HAVING count(*) >= $2::integer
ORDER BY count(*) DESC, u.id;

-- query 08
WITH unused AS (
    SELECT u.id, u.full_name, u.email
    FROM registry.users u
    WHERE NOT EXISTS (
        SELECT FROM registry.certificates c
        WHERE c.user_id = u.id AND c.issued_on <= $1::date
    )
)
SELECT u.full_name AS "Владелец", u.email AS "Почта",
       string_agg(p.name, ', ' ORDER BY p.name) AS "Отсутствующие назначения"
FROM unused u
LEFT JOIN registry.purposes p ON true
GROUP BY u.id, u.full_name, u.email
ORDER BY u.full_name, u.id;

-- query 09
WITH totals AS (
    SELECT i.name, count(c.id) AS issued_count
    FROM registry.certificates c
    RIGHT JOIN registry.issuers i ON i.id = c.issuer_id AND c.issued_on <= $1::date
    GROUP BY i.id
), ranked AS (
    SELECT *, dense_rank() OVER (ORDER BY issued_count DESC) AS position
    FROM totals
)
SELECT name AS "УЦ", issued_count AS "Выдано", position AS "Место"
FROM ranked
WHERE position <= $2::integer
ORDER BY position, name;

-- query 10
SELECT coalesce(p.name, 'Все назначения') AS "Назначение",
       count(c.id) AS "Выдано",
       round(avg(c.expires_on - c.issued_on), 1) AS "Среднее, дней",
       round((percentile_cont(0.5) WITHIN GROUP (
           ORDER BY c.expires_on - c.issued_on
       ))::numeric, 1) AS "Медиана, дней"
FROM registry.purposes p
LEFT JOIN registry.certificates c ON c.purpose_id = p.id AND c.issued_on <= $1::date
GROUP BY GROUPING SETS ((p.id, p.name), ())
ORDER BY grouping(p.id), p.name;
