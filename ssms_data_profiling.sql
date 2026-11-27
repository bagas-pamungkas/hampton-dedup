/* ============================================================================
   SCRIPT DATA PROFILING & VALIDASI KUALITAS DATA NASABAH INDIVIDU (SSMS) - v2
   ============================================================================
   Target skala : ~1.3 juta baris (optimasi single-pass scan + WITH (NOLOCK))
   Hak akses    : 100% READ-ONLY (pure SELECT, tanpa #temp table / DDL / DML)
   Kompatibilitas: SQL Server 2016 / 2017 / 2019 / 2022

   Diperkuat dengan standar publik Indonesia:
   - Kemendagri 38 kode provinsi NIK (termasuk DOB Papua 93-96) + kalender kabisat
   - DJP struktur NPWP 15 digit (cek all-zero, WP Badan 01/02/03, KPP 000, sequential)
   - KSEI struktur SID 15 karakter (IDD/IDF + DDMM + deteksi non-individu CPD/MFD/dll)
   - Kominfo prefix seluler Indonesia (081/082/083/085/087/088/089, +6208, ekor dummy)
   - RFC/OWASP struktur email + deteksi typo domain, disposable, SLD kosong, non-ASCII
   - Deteksi NBSP CHAR(160), notasi ilmiah Excel (E+), dan placeholder Indonesia

   CARA PAKAI DI SSMS:
   1. Tekan Ctrl + H (Find & Replace).
   2. Ganti semua:  dbo.NAMA_TABEL
      dengan nama schema.tabel asli Anda (contoh: dbo.tb_nasabah).
   3. Jalankan sekaligus (F5), ATAU blok/sorot per bagian lalu tekan F5.

   Kolom yang diasumsikan ada pada tabel:
     cif, name, sex, birthdate, ktp, sid, npwp, mother_name, hp, email
   ============================================================================ */


/* ============================================================================
   BAGIAN 1: RINGKASAN POPULASI & ANALISIS MULTI-ROW CIF
   ============================================================================ */

-- 1A. Ringkasan Populasi Baris vs CIF Unik
SELECT
    COUNT(*)                                                                AS total_rows,
    SUM(CASE WHEN cif IS NULL
               OR LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = ''
             THEN 1 ELSE 0 END)                                             AS cif_null_or_blank_rows,
    COUNT(DISTINCT NULLIF(
        LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))),
        ''
    ))                                                                      AS distinct_cif,
    CAST(1.0 * COUNT(*) / NULLIF(COUNT(DISTINCT NULLIF(
        LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))),
        ''
    )), 0) AS DECIMAL(10, 2))                                               AS avg_rows_per_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK);


-- 1B. Distribusi Jumlah Baris per CIF (1 row, 2 rows, dst.)
WITH cif_counts AS (
    SELECT
        LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) AS cif_clean,
        COUNT(*) AS row_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE cif IS NOT NULL
      AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) <> ''
    GROUP BY LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))
)
SELECT
    CASE
        WHEN row_cnt = 1              THEN '1 baris'
        WHEN row_cnt = 2              THEN '2 baris'
        WHEN row_cnt = 3              THEN '3 baris'
        WHEN row_cnt BETWEEN 4 AND 5  THEN '4-5 baris'
        WHEN row_cnt BETWEEN 6 AND 10 THEN '6-10 baris'
        ELSE '>10 baris'
    END                                                                     AS bucket_baris_per_cif,
    COUNT(*)                                                                AS jumlah_cif,
    SUM(row_cnt)                                                            AS total_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_cif
FROM cif_counts
GROUP BY
    CASE
        WHEN row_cnt = 1              THEN '1 baris'
        WHEN row_cnt = 2              THEN '2 baris'
        WHEN row_cnt = 3              THEN '3 baris'
        WHEN row_cnt BETWEEN 4 AND 5  THEN '4-5 baris'
        WHEN row_cnt BETWEEN 6 AND 10 THEN '6-10 baris'
        ELSE '>10 baris'
    END
ORDER BY MIN(row_cnt);


-- 1C. Konsistensi Atribut dalam 1 CIF yang Muncul >1 Baris
--     Mengecek apakah CIF multi-row memang hanya beda HP/Email (wajar),
--     atau ada konflik identitas inti (Name/Sex/Birthdate/KTP/SID/NPWP/Mother Name).
WITH per_cif AS (
    SELECT
        LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) AS cif_clean,
        COUNT(*) AS row_cnt,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(REPLACE(name, CHAR(160), ' ')))), ''))        AS dist_name,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(REPLACE(sex, CHAR(160), ' ')))), ''))         AS dist_sex,
        COUNT(DISTINCT birthdate)                                                             AS dist_birthdate,
        COUNT(DISTINCT NULLIF(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(ktp, CHAR(160), ' '))), ' ', ''), '-', ''), '.', ''), '')) AS dist_ktp,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(REPLACE(sid, CHAR(160), ' ')))), ''))         AS dist_sid,
        COUNT(DISTINCT NULLIF(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(npwp, CHAR(160), ' '))), '.', ''), '-', ''), ' ', ''), '')) AS dist_npwp,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(REPLACE(mother_name, CHAR(160), ' ')))), '')) AS dist_mother_name,
        COUNT(DISTINCT NULLIF(REPLACE(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(hp, CHAR(160), ' '))), ' ', ''), '-', ''), '(', ''), ')', ''), '')) AS dist_hp,
        COUNT(DISTINCT NULLIF(LOWER(LTRIM(RTRIM(REPLACE(email, CHAR(160), ' ')))), ''))       AS dist_email
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE cif IS NOT NULL
      AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) <> ''
    GROUP BY LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))
    HAVING COUNT(*) > 1
)
SELECT
    COUNT(*)                                                                AS total_cif_multi_row,
    COALESCE(SUM(CASE WHEN dist_hp > 1          THEN 1 ELSE 0 END), 0)      AS cif_beda_hp_wajar,
    COALESCE(SUM(CASE WHEN dist_email > 1       THEN 1 ELSE 0 END), 0)      AS cif_beda_email_wajar,
    COALESCE(SUM(CASE WHEN dist_name > 1        THEN 1 ELSE 0 END), 0)      AS cif_konflik_name,
    COALESCE(SUM(CASE WHEN dist_sex > 1         THEN 1 ELSE 0 END), 0)      AS cif_konflik_sex,
    COALESCE(SUM(CASE WHEN dist_birthdate > 1   THEN 1 ELSE 0 END), 0)      AS cif_konflik_birthdate,
    COALESCE(SUM(CASE WHEN dist_ktp > 1         THEN 1 ELSE 0 END), 0)      AS cif_konflik_ktp,
    COALESCE(SUM(CASE WHEN dist_sid > 1         THEN 1 ELSE 0 END), 0)      AS cif_konflik_sid,
    COALESCE(SUM(CASE WHEN dist_npwp > 1        THEN 1 ELSE 0 END), 0)      AS cif_konflik_npwp,
    COALESCE(SUM(CASE WHEN dist_mother_name > 1 THEN 1 ELSE 0 END), 0)      AS cif_konflik_mother_name,
    COALESCE(SUM(CASE WHEN dist_hp <= 1 AND dist_email <= 1
                       AND dist_name <= 1 AND dist_sex <= 1 AND dist_birthdate <= 1
                       AND dist_ktp <= 1 AND dist_sid <= 1 AND dist_npwp <= 1
                       AND dist_mother_name <= 1
                      THEN 1 ELSE 0 END), 0)                                AS cif_duplikat_identik_atau_null
FROM per_cif;


/* ============================================================================
   BAGIAN 2: KELENGKAPAN DATA (COMPLETENESS - SINGLE-PASS SCAN)
   ============================================================================ */

WITH agg AS (
    SELECT
        COUNT(*) AS total_rows,

        SUM(CASE WHEN cif IS NULL THEN 1 ELSE 0 END) AS cif_null,
        SUM(CASE WHEN cif IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(cif, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS cif_blank,

        SUM(CASE WHEN name IS NULL THEN 1 ELSE 0 END) AS name_null,
        SUM(CASE WHEN name IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(name, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS name_blank,

        SUM(CASE WHEN sex IS NULL THEN 1 ELSE 0 END) AS sex_null,
        SUM(CASE WHEN sex IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(sex, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS sex_blank,

        SUM(CASE WHEN birthdate IS NULL THEN 1 ELSE 0 END) AS birthdate_null,
        0 AS birthdate_blank,

        SUM(CASE WHEN ktp IS NULL THEN 1 ELSE 0 END) AS ktp_null,
        SUM(CASE WHEN ktp IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(ktp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS ktp_blank,

        SUM(CASE WHEN sid IS NULL THEN 1 ELSE 0 END) AS sid_null,
        SUM(CASE WHEN sid IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(sid, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS sid_blank,

        SUM(CASE WHEN npwp IS NULL THEN 1 ELSE 0 END) AS npwp_null,
        SUM(CASE WHEN npwp IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(npwp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS npwp_blank,

        SUM(CASE WHEN mother_name IS NULL THEN 1 ELSE 0 END) AS mother_name_null,
        SUM(CASE WHEN mother_name IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(mother_name, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS mother_name_blank,

        SUM(CASE WHEN hp IS NULL THEN 1 ELSE 0 END) AS hp_null,
        SUM(CASE WHEN hp IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(hp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS hp_blank,

        SUM(CASE WHEN email IS NULL THEN 1 ELSE 0 END) AS email_null,
        SUM(CASE WHEN email IS NOT NULL AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(email, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) = '' THEN 1 ELSE 0 END) AS email_blank
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
)
SELECT
    v.col_name,
    a.total_rows,
    v.null_cnt,
    CAST(100.0 * v.null_cnt / NULLIF(a.total_rows, 0) AS DECIMAL(6, 2)) AS null_pct,
    v.blank_cnt,
    CAST(100.0 * v.blank_cnt / NULLIF(a.total_rows, 0) AS DECIMAL(6, 2)) AS blank_pct,
    a.total_rows - v.null_cnt - v.blank_cnt AS populated_cnt,
    CAST(100.0 * (a.total_rows - v.null_cnt - v.blank_cnt) / NULLIF(a.total_rows, 0) AS DECIMAL(6, 2)) AS populated_pct
FROM agg a
CROSS APPLY (VALUES
    (1,  'cif',         a.cif_null,         a.cif_blank),
    (2,  'name',        a.name_null,        a.name_blank),
    (3,  'sex',         a.sex_null,         a.sex_blank),
    (4,  'birthdate',   a.birthdate_null,   a.birthdate_blank),
    (5,  'ktp',         a.ktp_null,         a.ktp_blank),
    (6,  'sid',         a.sid_null,         a.sid_blank),
    (7,  'npwp',        a.npwp_null,        a.npwp_blank),
    (8,  'mother_name', a.mother_name_null, a.mother_name_blank),
    (9,  'hp',          a.hp_null,          a.hp_blank),
    (10, 'email',       a.email_null,       a.email_blank)
) v(ord, col_name, null_cnt, blank_cnt)
ORDER BY v.ord;


/* ============================================================================
   BAGIAN 3: VALIDASI & KOMPOSISI DETAIL PER KOLOM
   ============================================================================ */

-- ----------------------------------------------------------------------------
-- 3.1. SEX — Distribusi Nilai Mentah (Ekspektasi Valid: 'M' dan 'F')
-- ----------------------------------------------------------------------------
SELECT
    CASE
        WHEN sex IS NULL                                                        THEN 'NULL'
        WHEN LTRIM(RTRIM(REPLACE(sex, CHAR(160), ' '))) = ''                    THEN 'BLANK / SPASI'
        WHEN sex COLLATE Latin1_General_BIN2 IN ('M', 'F')                      THEN 'VALID (M/F)'
        WHEN UPPER(LTRIM(RTRIM(REPLACE(sex, CHAR(160), ' ')))) IN ('M', 'F')    THEN 'PERLU CLEANUP (lowercase / spasi)'
        ELSE 'INVALID (BUKAN M/F)'
    END                                                                         AS status_sex,
    CASE WHEN sex IS NULL THEN '<NULL>' ELSE '[' + sex + ']' END COLLATE Latin1_General_BIN2 AS raw_value,
    DATALENGTH(sex)                                                             AS byte_len,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM dbo.NAMA_TABEL WITH (NOLOCK)
GROUP BY
    CASE
        WHEN sex IS NULL                                                        THEN 'NULL'
        WHEN LTRIM(RTRIM(REPLACE(sex, CHAR(160), ' '))) = ''                    THEN 'BLANK / SPASI'
        WHEN sex COLLATE Latin1_General_BIN2 IN ('M', 'F')                      THEN 'VALID (M/F)'
        WHEN UPPER(LTRIM(RTRIM(REPLACE(sex, CHAR(160), ' ')))) IN ('M', 'F')    THEN 'PERLU CLEANUP (lowercase / spasi)'
        ELSE 'INVALID (BUKAN M/F)'
    END,
    CASE WHEN sex IS NULL THEN '<NULL>' ELSE '[' + sex + ']' END COLLATE Latin1_General_BIN2,
    DATALENGTH(sex)
ORDER BY jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.2A. BIRTHDATE — Status Validitas Tanggal Lahir
-- ----------------------------------------------------------------------------
WITH bd AS (
    SELECT
        birthdate,
        CASE
            WHEN birthdate IS NULL THEN NULL
            ELSE (CONVERT(INT, CONVERT(CHAR(8), GETDATE(), 112))
                - CONVERT(INT, CONVERT(CHAR(8), birthdate, 112))) / 10000
        END AS umur
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
)
SELECT
    status_birthdate,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total,
    MIN(birthdate)                                                              AS min_date,
    MAX(birthdate)                                                              AS max_date
FROM (
    SELECT
        birthdate,
        CASE
            WHEN birthdate IS NULL                                                          THEN '1. NULL'
            WHEN birthdate > CAST(GETDATE() AS DATE)                                        THEN '2. INVALID - TANGGAL MASA DEPAN (> HARI INI)'
            WHEN birthdate IN ('1753-01-01', '1899-12-30', '1900-01-01', '1900-01-02', '1901-01-01', '1970-01-01', '1999-12-31', '2000-01-01')
                                                                                            THEN '4. SUSPECT - TANGGAL DEFAULT/PLACEHOLDER'
            WHEN birthdate < '1900-01-01'                                                   THEN '3. INVALID - TERLALU TUA (< 1900-01-01)'
            WHEN umur > 100                                                                 THEN '5. SUSPECT - UMUR > 100 TAHUN'
            WHEN umur < 17                                                                  THEN '6. SUSPECT - DI BAWAH 17 TAHUN'
            ELSE '7. VALID (UMUR 17 - 100 TAHUN)'
        END AS status_birthdate
    FROM bd
) x
GROUP BY status_birthdate
ORDER BY status_birthdate;


-- 3.2B. BIRTHDATE — Top 20 Tanggal Lahir Paling Sering Muncul (deteksi tanggal dummy)
SELECT TOP 20
    birthdate,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE birthdate IS NOT NULL
GROUP BY birthdate
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.3A. HP — Validitas Nomor HP (Kominfo prefix, all-zero, ekor dummy, +6208, Excel E+)
-- ----------------------------------------------------------------------------
WITH hp_prep AS (
    SELECT
        hp,
        hp_trim,
        hp_stripped,
        hp_digits,
        CASE
            WHEN hp_stripped LIKE '+628%' THEN '0' + SUBSTRING(hp_digits, 3, 50)
            WHEN hp_stripped LIKE '628%'  THEN '0' + SUBSTRING(hp_digits, 3, 50)
            WHEN hp_stripped LIKE '08%'   THEN hp_digits
            ELSE ''
        END AS hp_id_norm
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(hp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) AS hp_trim
    ) a
    CROSS APPLY (
        SELECT REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(a.hp_trim, ' ', ''), '-', ''), '(', ''), ')', ''), '.', '') AS hp_stripped
    ) b
    CROSS APPLY (
        SELECT REPLACE(b.hp_stripped, '+', '') AS hp_digits
    ) c
)
SELECT
    status_hp,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN hp IS NULL                                                     THEN '01. NULL'
            WHEN hp_trim = ''                                                   THEN '02. BLANK / SPASI'
            WHEN hp_digits = ''                                                 THEN '05. INVALID - DUMMY / TEKS PLACEHOLDER'
            WHEN hp_digits NOT LIKE '%[^0]%'                                    THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(hp_digits) >= 2 AND REPLACE(hp_digits, LEFT(hp_digits, 1), '') = ''
                                                                                THEN '04. INVALID - ANGKA BERULANG (1111.../8888.../9999...)'
            WHEN UPPER(hp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'NO HP', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR (LEN(hp_trim) >= 2 AND REPLACE(hp_trim, LEFT(hp_trim, 1), '') = '')
                                                                                THEN '05. INVALID - DUMMY / TEKS PLACEHOLDER'
            WHEN hp_trim LIKE '%[/,;]%'                                         THEN '06. INVALID - MULTIPLE NOMOR DALAM 1 CELL'
            WHEN UPPER(hp_trim) LIKE '%[0-9]E+[0-9]%' OR UPPER(hp_trim) LIKE '%[0-9]E-[0-9]%'
                                                                                THEN '07. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN hp_digits LIKE '%[^0-9]%' OR CHARINDEX('+', hp_stripped, 2) > 0
                                                                                THEN '08. INVALID - MENGANDUNG HURUF / SIMBOL ANEH'
            WHEN hp_id_norm <> ''
                 AND (
                     (LEN(hp_id_norm) >= 5 AND REPLACE(SUBSTRING(hp_id_norm, 3, 50), SUBSTRING(hp_id_norm, 3, 1), '') = '')
                     OR (LEN(hp_id_norm) >= 8 AND REPLACE(SUBSTRING(hp_id_norm, 5, 50), SUBSTRING(hp_id_norm, 5, 1), '') = '')
                     OR (LEN(hp_id_norm) >= 8 AND REPLACE(SUBSTRING(hp_id_norm, 3, 50), SUBSTRING(hp_id_norm, 3, 2), '') = '')
                     OR hp_id_norm IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
                 )                                                              THEN '09. INVALID - POLA HP DUMMY (08000.../0812000.../08121212.../08123456789)'
            WHEN LEN(hp_digits) < 9                                             THEN '10. INVALID - TERLALU PENDEK (< 9 DIGIT)'
            WHEN LEN(hp_digits) > 15                                            THEN '11. INVALID - TERLALU PANJANG (> 15 DIGIT)'
            WHEN hp_id_norm <> ''
                 AND LEN(hp_id_norm) BETWEEN 10 AND 14
                 AND (LEFT(hp_id_norm, 3) NOT IN ('081', '082', '083', '085', '087', '088', '089')
                      OR SUBSTRING(hp_id_norm, 4, 1) = '0')                     THEN '12. INVALID - PREFIX OPERATOR TIDAK TERDAFTAR (080x/084x/086x/08x0)'
            WHEN hp_id_norm <> '' AND LEN(hp_id_norm) BETWEEN 10 AND 14         THEN '17. VALID - HP INDONESIA (08xx / 628xx / +628xx, 10-14 DIGIT)'
            WHEN (hp_stripped LIKE '+6208%' OR hp_stripped LIKE '6208%' OR hp_stripped LIKE '00628%')
                 AND LEN(hp_digits) BETWEEN 12 AND 16                           THEN '13. SUSPECT - FORMAT +6208 / 6208 / 00628 (KELEBIHAN 0 / PERLU NORMALISASI)'
            WHEN hp_stripped LIKE '8%' AND LEN(hp_digits) BETWEEN 9 AND 13      THEN '14. SUSPECT - KURANG ANGKA 0 DI DEPAN (diawali 8, mis. 812...)'
            WHEN hp_stripped LIKE '0%' AND hp_stripped NOT LIKE '08%'           THEN '15. SUSPECT - TELEPON RUMAH / LANDLINE (021/022/dll)'
            ELSE                                                                     '16. SUSPECT - NOMOR LUAR NEGERI / PREFIX LAIN'
        END AS status_hp
    FROM hp_prep
) x
GROUP BY status_hp
ORDER BY status_hp;


-- 3.3B. HP — Top 20 Nomor HP yang Dipakai di Banyak CIF (deteksi dummy / nomor cabang / sales)
SELECT TOP 20
    LTRIM(RTRIM(hp))                                                            AS hp_raw,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE hp IS NOT NULL AND LTRIM(RTRIM(REPLACE(hp, CHAR(160), ' '))) <> ''
GROUP BY LTRIM(RTRIM(hp))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.4A. EMAIL — Validitas Format Email, Dummy, Typo Domain, & Disposable
-- ----------------------------------------------------------------------------
WITH em_prep AS (
    SELECT
        email,
        e,
        local_part,
        domain_part,
        CASE
            WHEN CHARINDEX('.', domain_part) > 0
            THEN REVERSE(LEFT(
                    REVERSE(domain_part),
                    CASE WHEN CHARINDEX('.', REVERSE(domain_part)) > 1
                         THEN CHARINDEX('.', REVERSE(domain_part)) - 1
                         ELSE 0 END
                 ))
            ELSE ''
        END AS tld
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT LOWER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(email, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS e
    ) a
    CROSS APPLY (
        SELECT
            LEFT(a.e, CASE WHEN CHARINDEX('@', a.e) > 1 THEN CHARINDEX('@', a.e) - 1 ELSE 0 END) AS local_part,
            CASE WHEN CHARINDEX('@', a.e) > 0 THEN SUBSTRING(a.e, CHARINDEX('@', a.e) + 1, LEN(a.e)) ELSE '' END AS domain_part
    ) b
)
SELECT
    status_email,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN email IS NULL                                                  THEN '01. NULL'
            WHEN e = ''                                                         THEN '02. BLANK / SPASI'
            WHEN e NOT LIKE '%[^0]%'                                            THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(e) >= 2 AND REPLACE(e, LEFT(e, 1), '') = ''                THEN '04. INVALID - KARAKTER BERULANG (---- / xxxx)'
            WHEN e IN ('-', '.', 'na', 'n/a', 'none', 'null', 'tidak ada', 'tidakada', 'noemail', 'no email', 'belum ada', 'belumada', 'kosong', 'xxx', 'test', 'dummy')
                 OR local_part IN ('noemail', 'no_email', 'no-email', 'nomail', 'no_mail', 'tanpaemail', 'none', 'null', 'na', 'tidakada', 'tidak_ada', 'tidak-ada', 'belumada', 'belum_ada', 'belum-ada', 'kosong', 'test', 'testing', 'dummy', 'xxx', 'xxxx', '0000', '00000', 'abc', 'abcd', 'asdf', 'qwerty', '123', '1234', '12345', '123456', 'anonim')
                 OR domain_part IN ('test.com', 'dummy.com', 'example.com', 'email.com', 'mail.com', 'noemail.com', 'none.com', 'na.com', 'xxx.com', 'a.com', 'b.c', 'abc.com', 'xyz.com')
                 OR (LEN(local_part) = 1 AND (CASE WHEN CHARINDEX('.', domain_part) > 1 THEN CHARINDEX('.', domain_part) - 1 ELSE 0 END) = 1)
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN e LIKE '%[,;]%' OR (LEN(e) - LEN(REPLACE(e, '@', ''))) > 1     THEN '06. INVALID - MULTIPLE EMAIL DALAM 1 CELL'
            WHEN e LIKE '% %'                                                   THEN '07. INVALID - MENGANDUNG SPASI'
            WHEN (LEN(e) - LEN(REPLACE(e, '@', ''))) <> 1
                 OR e COLLATE Latin1_General_BIN2 LIKE '%[^a-z0-9._%+@-]%'
                 OR local_part = ''
                 OR LEFT(local_part, 1) = '.' OR RIGHT(local_part, 1) = '.'
                 OR local_part LIKE '%..%'
                 OR domain_part = ''
                 OR CHARINDEX('.', domain_part) = 0
                 OR LEFT(domain_part, 1) IN ('.', '-') OR RIGHT(domain_part, 1) IN ('.', '-')
                 OR domain_part LIKE '%..%'
                 OR domain_part LIKE '%.-%'
                 OR domain_part LIKE '%-.%'
                 OR domain_part IN ('co.id', 'or.id', 'ac.id', 'go.id', 'net.id', 'web.id', 'sch.id', 'biz.id', 'my.id', 'com.sg', 'co.uk')
                 OR LEN(tld) < 2
                 OR tld COLLATE Latin1_General_BIN2 LIKE '%[^a-z]%'             THEN '08. INVALID - FORMAT EMAIL TIDAK VALID'
            WHEN domain_part IN (
                     'gamil.com', 'gmial.com', 'gmal.com', 'gmaill.com', 'gnail.com', 'gimail.com',
                     'gmail.con', 'gmail.co', 'gmail.cm', 'gmail.cmo', 'gmail.om', 'gmail.cim', 'gmail.id', 'gmail.co.id',
                     'yaho.com', 'yahooo.com', 'yhoo.com', 'yahho.com', 'yahoo.con', 'yahoo.co', 'yahoo.cm', 'yaho.co.id', 'yahoo.co.i',
                     'ymail.con', 'hotmial.com', 'hotmal.com', 'hotmail.con', 'hotmail.co',
                     'outlok.com', 'outlook.con', 'icloud.con', 'iclud.com'
                 )                                                              THEN '09. SUSPECT - TYPO DOMAIN POPULER (gamil/yaho/gmail.con/dll)'
            WHEN domain_part IN (
                     'mailinator.com', 'yopmail.com', 'guerrillamail.com', '10minutemail.com',
                     'tempmail.com', 'temp-mail.org', 'throwaway.email', 'sharklasers.com',
                     'trashmail.com', 'dispostable.com', 'getnada.com', 'maildrop.cc'
                 )                                                              THEN '10. SUSPECT - DISPOSABLE / BURNER EMAIL'
            ELSE                                                                     '11. VALID - FORMAT EMAIL STANDAR'
        END AS status_email
    FROM em_prep
) x
GROUP BY status_email
ORDER BY status_email;


-- 3.4B. EMAIL — Top 25 Domain Email (cek typo lain atau domain kantor)
SELECT TOP 25
    SUBSTRING(e, CHARINDEX('@', e) + 1, LEN(e))                                 AS domain_email,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT LOWER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(email, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS e
) a
WHERE e IS NOT NULL AND CHARINDEX('@', e) > 1
GROUP BY SUBSTRING(e, CHARINDEX('@', e) + 1, LEN(e))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- 3.4C. EMAIL — Top 20 Alamat Email yang Dipakai di Banyak CIF (deteksi dummy/shared/admin/sales)
SELECT TOP 20
    LOWER(LTRIM(RTRIM(REPLACE(email, CHAR(160), ' '))))                         AS email_clean,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE email IS NOT NULL AND LTRIM(RTRIM(REPLACE(email, CHAR(160), ' '))) <> ''
GROUP BY LOWER(LTRIM(RTRIM(REPLACE(email, CHAR(160), ' '))))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.5A. KTP (NIK) — Validitas Format 16 Digit, 38 Provinsi Kemendagri, & Kalender
-- ----------------------------------------------------------------------------
WITH ktp_prep AS (
    SELECT
        ktp,
        ktp_trim,
        ktp_stripped,
        nik_dd,
        CASE WHEN nik_dd > 40 THEN nik_dd - 40 ELSE nik_dd END                  AS nik_dd_actual,
        nik_mm,
        nik_yy
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(ktp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) AS ktp_trim
    ) a
    CROSS APPLY (
        SELECT REPLACE(REPLACE(REPLACE(a.ktp_trim, ' ', ''), '-', ''), '.', '') AS ktp_stripped
    ) b
    CROSS APPLY (
        SELECT
            CASE WHEN LEN(b.ktp_stripped) = 16 AND b.ktp_stripped NOT LIKE '%[^0-9]%'
                 THEN TRY_CAST(SUBSTRING(b.ktp_stripped, 7, 2) AS INT) END      AS nik_dd,
            CASE WHEN LEN(b.ktp_stripped) = 16 AND b.ktp_stripped NOT LIKE '%[^0-9]%'
                 THEN TRY_CAST(SUBSTRING(b.ktp_stripped, 9, 2) AS INT) END      AS nik_mm,
            CASE WHEN LEN(b.ktp_stripped) = 16 AND b.ktp_stripped NOT LIKE '%[^0-9]%'
                 THEN TRY_CAST(SUBSTRING(b.ktp_stripped, 11, 2) AS INT) END     AS nik_yy
    ) c
)
SELECT
    status_ktp,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN ktp IS NULL                                                    THEN '01. NULL'
            WHEN ktp_trim = ''                                                  THEN '02. BLANK / SPASI'
            WHEN ktp_stripped = ''                                              THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN ktp_stripped NOT LIKE '%[^0]%'                                 THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(ktp_stripped) >= 2 AND REPLACE(ktp_stripped, LEFT(ktp_stripped, 1), '') = ''
                                                                                THEN '04. INVALID - ANGKA BERULANG (1111.../9999...)'
            WHEN UPPER(ktp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR ktp_stripped IN ('1234567890123456', '0123456789012345', '9876543210987654')
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN UPPER(ktp_trim) LIKE '%[0-9]E+[0-9]%' OR UPPER(ktp_trim) LIKE '%[0-9]E-[0-9]%'
                                                                                THEN '06. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN ktp_stripped LIKE '%[^0-9]%'                                   THEN '07. INVALID - MENGANDUNG HURUF / SIMBOL LAIN'
            WHEN LEN(ktp_stripped) < 16                                         THEN '08. INVALID - KURANG DARI 16 DIGIT'
            WHEN LEN(ktp_stripped) > 16                                         THEN '09. INVALID - LEBIH DARI 16 DIGIT'
            WHEN LEFT(ktp_stripped, 2) NOT IN (
                     '11','12','13','14','15','16','17','18','19','21',
                     '31','32','33','34','35','36',
                     '51','52','53',
                     '61','62','63','64','65',
                     '71','72','73','74','75','76',
                     '81','82',
                     '91','92','93','94','95','96'
                 )
                 OR SUBSTRING(ktp_stripped, 3, 2) = '00'
                 OR SUBSTRING(ktp_stripped, 5, 2) = '00'
                 OR NOT ((nik_dd BETWEEN 1 AND 31) OR (nik_dd BETWEEN 41 AND 71))
                 OR NOT (nik_mm BETWEEN 1 AND 12)
                 OR (nik_mm IN (4, 6, 9, 11) AND nik_dd_actual > 30)
                 OR (nik_mm = 2 AND nik_dd_actual > 29)
                 OR (nik_mm = 2 AND nik_dd_actual = 29 AND (nik_yy % 4) <> 0)
                 OR RIGHT(ktp_stripped, 4) = '0000'                             THEN '10. SUSPECT - 16 DIGIT TAPI STRUKTUR NIK TIDAK VALID (provinsi/kalender/seq 0000)'
            WHEN ktp_trim <> ktp_stripped                                       THEN '11. PERLU CLEANUP - 16 DIGIT VALID TAPI ADA SPASI/TITIK/STRIP'
            ELSE                                                                     '12. VALID - 16 DIGIT NUMERIC & STRUKTUR NIK WAJAR'
        END AS status_ktp
    FROM ktp_prep
) x
GROUP BY status_ktp
ORDER BY status_ktp;


-- 3.5B. KTP — Cross-Check NIK Valid 16 Digit vs Kolom BIRTHDATE & SEX
WITH nik_valid AS (
    SELECT
        birthdate,
        UPPER(LTRIM(RTRIM(REPLACE(sex, CHAR(160), ' '))))                       AS sex_clean,
        TRY_CAST(SUBSTRING(ktp_stripped, 7, 2) AS INT)                          AS nik_dd_raw,
        TRY_CAST(SUBSTRING(ktp_stripped, 9, 2) AS INT)                          AS nik_mm,
        TRY_CAST(SUBSTRING(ktp_stripped, 11, 2) AS INT)                         AS nik_yy
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT REPLACE(REPLACE(REPLACE(
            LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(ktp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))),
            ' ', ''), '-', ''), '.', '') AS ktp_stripped
    ) a
    WHERE ktp IS NOT NULL
      AND LEN(ktp_stripped) = 16
      AND ktp_stripped NOT LIKE '%[^0-9]%'
      AND REPLACE(ktp_stripped, LEFT(ktp_stripped, 1), '') <> ''
)
SELECT
    status_crosscheck_nik,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_dari_nik_16digit
FROM (
    SELECT
        CASE
            WHEN NOT ((nik_dd_raw BETWEEN 1 AND 31) OR (nik_dd_raw BETWEEN 41 AND 71))
                 OR NOT (nik_mm BETWEEN 1 AND 12)                               THEN '1. NIK DD/MM TIDAK VALID'
            WHEN birthdate IS NULL OR sex_clean NOT IN ('M', 'F')               THEN '2. TIDAK BISA DICEK (birthdate/sex kosong atau invalid)'
            WHEN (CASE WHEN nik_dd_raw > 40 THEN nik_dd_raw - 40 ELSE nik_dd_raw END) = DAY(birthdate)
                 AND nik_mm = MONTH(birthdate)
                 AND nik_yy = (YEAR(birthdate) % 100)
                 AND ((nik_dd_raw BETWEEN 1 AND 31 AND sex_clean = 'M')
                   OR (nik_dd_raw BETWEEN 41 AND 71 AND sex_clean = 'F'))       THEN '3. COCOK KEDUANYA (Birthdate & Sex sesuai NIK)'
            WHEN (CASE WHEN nik_dd_raw > 40 THEN nik_dd_raw - 40 ELSE nik_dd_raw END) = DAY(birthdate)
                 AND nik_mm = MONTH(birthdate)
                 AND nik_yy = (YEAR(birthdate) % 100)                           THEN '4. BIRTHDATE COCOK, SEX BEDA DENGAN NIK'
            WHEN ((nik_dd_raw BETWEEN 1 AND 31 AND sex_clean = 'M')
               OR (nik_dd_raw BETWEEN 41 AND 71 AND sex_clean = 'F'))           THEN '5. SEX COCOK, BIRTHDATE BEDA DENGAN NIK'
            ELSE                                                                     '6. BIRTHDATE & SEX KEDUANYA BEDA DENGAN NIK'
        END AS status_crosscheck_nik
    FROM nik_valid
) x
GROUP BY status_crosscheck_nik
ORDER BY status_crosscheck_nik;


-- ----------------------------------------------------------------------------
-- 3.6. NPWP — Validitas NPWP (Format Lama 15 Digit + Cek 00000, WP Badan, KPP 000)
-- ----------------------------------------------------------------------------
WITH npwp_prep AS (
    SELECT
        npwp,
        npwp_trim,
        npwp_stripped
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(npwp, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' '))) AS npwp_trim
    ) a
    CROSS APPLY (
        SELECT REPLACE(REPLACE(REPLACE(a.npwp_trim, '.', ''), '-', ''), ' ', '') AS npwp_stripped
    ) b
)
SELECT
    status_npwp,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN npwp IS NULL                                                   THEN '01. NULL'
            WHEN npwp_trim = ''                                                 THEN '02. BLANK / SPASI'
            WHEN npwp_stripped = ''                                             THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN npwp_stripped NOT LIKE '%[^0]%'                                THEN '03. INVALID - HANYA NOL (00000 / 00.000.000.0-000.000)'
            WHEN LEN(npwp_stripped) >= 2 AND REPLACE(npwp_stripped, LEFT(npwp_stripped, 1), '') = ''
                                                                                THEN '04. INVALID - ANGKA BERULANG (1111.../9999...)'
            WHEN UPPER(npwp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO NPWP', 'TIDAK PUNYA', 'KOSONG', 'XXX', 'DUMMY')
                 OR npwp_stripped IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN UPPER(npwp_trim) LIKE '%[0-9]E+[0-9]%' OR UPPER(npwp_trim) LIKE '%[0-9]E-[0-9]%'
                                                                                THEN '06. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN npwp_stripped LIKE '%[^0-9]%'                                  THEN '07. INVALID - MENGANDUNG HURUF / SIMBOL LAIN'
            WHEN LEN(npwp_stripped) = 15
                 AND (LEFT(npwp_stripped, 2) = '00'
                      OR SUBSTRING(npwp_stripped, 3, 6) = '000000'
                      OR SUBSTRING(npwp_stripped, 10, 3) = '000')               THEN '08. SUSPECT - 15 DIGIT STRUKTUR DUMMY (awal 00 / reg 000000 / KPP 000)'
            WHEN LEN(npwp_stripped) = 15 AND LEFT(npwp_stripped, 2) IN ('01', '02', '03')
                                                                                THEN '09. SUSPECT - 15 DIGIT PREFIX WP BADAN (01/02/03) DI DATA INDIVIDU'
            WHEN LEN(npwp_stripped) = 15 AND npwp_trim = npwp_stripped          THEN '10. VALID - 15 DIGIT (FORMAT LAMA - POLOS)'
            WHEN LEN(npwp_stripped) = 15 AND npwp_trim <> npwp_stripped         THEN '11. VALID - 15 DIGIT (FORMAT LAMA - DENGAN TITIK/STRIP)'
            WHEN LEN(npwp_stripped) = 16                                        THEN '12. INFO - 16 DIGIT NUMERIC (FORMAT BARU / NIK)'
            ELSE                                                                     '13. INVALID - PANJANG BUKAN 15/16 DIGIT'
        END AS status_npwp
    FROM npwp_prep
) x
GROUP BY status_npwp
ORDER BY status_npwp;


-- ----------------------------------------------------------------------------
-- 3.7A. SID — Validitas SID KSEI Individu (15 Karakter: IDD/IDF + DDMM + 8 digit)
-- ----------------------------------------------------------------------------
WITH sid_prep AS (
    SELECT
        sid,
        sid_clean,
        CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
             THEN TRY_CAST(SUBSTRING(sid_clean, 4, 2) AS INT) END               AS sid_dd,
        CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
             THEN TRY_CAST(SUBSTRING(sid_clean, 6, 2) AS INT) END               AS sid_mm
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT UPPER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(sid, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS sid_clean
    ) a
)
SELECT
    status_sid,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN sid IS NULL                                                    THEN '01. NULL'
            WHEN sid_clean = ''                                                 THEN '02. BLANK / SPASI'
            WHEN sid_clean NOT LIKE '%[^0]%'                                    THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(sid_clean) >= 2 AND REPLACE(sid_clean, LEFT(sid_clean, 1), '') = ''
                                                                                THEN '04. INVALID - KARAKTER BERULANG (1111.../AAAA...)'
            WHEN sid_clean IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO SID', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN sid_clean LIKE '%[^A-Z0-9]%'                                   THEN '06. INVALID - MENGANDUNG SPASI / SIMBOL'
            WHEN LEN(sid_clean) <> 15                                           THEN '07. INVALID - PANJANG BUKAN 15 KARAKTER'
            WHEN sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 AND REPLACE(SUBSTRING(sid_clean, 4, 12), SUBSTRING(sid_clean, 4, 1), '') = ''
                                                                                THEN '08. INVALID - PREFIX + ANGKA BERULANG/NOL (mis. IDD000000000000)'
            WHEN sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 AND LEFT(sid_clean, 2) IN ('CP', 'MF', 'IB', 'IF', 'SC', 'IS', 'PF', 'FD', 'OT')
                 AND SUBSTRING(sid_clean, 3, 1) IN ('D', 'F')                   THEN '09. SUSPECT - PREFIX SID NON-INDIVIDU (CP/MF/IB/IF/SC/dll)'
            WHEN sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 AND LEFT(sid_clean, 3) NOT IN ('IDD', 'IDF')                   THEN '10. INVALID - PREFIX SID TIDAK DIKENAL (BUKAN IDD/IDF)'
            WHEN sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 AND LEFT(sid_clean, 3) IN ('IDD', 'IDF')
                 AND (NOT (sid_dd BETWEEN 1 AND 31)
                      OR NOT (sid_mm BETWEEN 1 AND 12)
                      OR (sid_mm IN (4, 6, 9, 11) AND sid_dd > 30)
                      OR (sid_mm = 2 AND sid_dd > 29))                          THEN '11. SUSPECT - IDD/IDF TAPI DDMM POSISI 4-7 TIDAK VALID'
            WHEN sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 AND LEFT(sid_clean, 3) IN ('IDD', 'IDF')                       THEN '12. VALID - SID KSEI INDIVIDU (IDD/IDF + DDMM + 8 DIGIT)'
            ELSE                                                                     '13. PERLU CEK - 15 KARAKTER ALFANUMERIK (POLA LAIN)'
        END AS status_sid
    FROM sid_prep
) x
GROUP BY status_sid
ORDER BY status_sid;


-- 3.7B. SID — Distribusi Top 20 Prefix (3 Karakter Pertama) & Panjang SID
SELECT TOP 20
    LEFT(sid_clean, 3)                                                          AS prefix_3char,
    LEN(sid_clean)                                                              AS panjang_sid,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT UPPER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(sid, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS sid_clean
) a
WHERE sid_clean IS NOT NULL AND sid_clean <> ''
GROUP BY LEFT(sid_clean, 3), LEN(sid_clean)
ORDER BY jumlah_baris DESC;


-- 3.7C. SID — Cross-Check DDMM pada SID Individu (IDD/IDF posisi 4-7) vs BIRTHDATE
WITH sid_valid AS (
    SELECT
        birthdate,
        TRY_CAST(SUBSTRING(sid_clean, 4, 2) AS INT)                             AS sid_dd,
        TRY_CAST(SUBSTRING(sid_clean, 6, 2) AS INT)                             AS sid_mm
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT UPPER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(sid, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS sid_clean
    ) a
    WHERE sid IS NOT NULL
      AND LEN(sid_clean) = 15
      AND LEFT(sid_clean, 3) IN ('IDD', 'IDF')
      AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
      AND REPLACE(SUBSTRING(sid_clean, 4, 12), SUBSTRING(sid_clean, 4, 1), '') <> ''
)
SELECT
    status_crosscheck_sid,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_dari_sid_individu
FROM (
    SELECT
        CASE
            WHEN birthdate IS NULL                                              THEN '1. TIDAK BISA DICEK (birthdate NULL)'
            WHEN sid_dd = DAY(birthdate) AND sid_mm = MONTH(birthdate)          THEN '2. COCOK (DDMM SID sesuai Birthdate)'
            ELSE                                                                     '3. BEDA (DDMM SID tidak cocok dengan Birthdate)'
        END AS status_crosscheck_sid
    FROM sid_valid
) x
GROUP BY status_crosscheck_sid
ORDER BY status_crosscheck_sid;


-- ----------------------------------------------------------------------------
-- 3.8A. NAME — Validitas Nama Nasabah Individu (deteksi dummy, korporasi, simbol)
-- ----------------------------------------------------------------------------
WITH nm_prep AS (
    SELECT
        name,
        nm_clean,
        ' ' + nm_clean + ' ' AS nm_pad
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT UPPER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(name, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS nm_clean
    ) a
)
SELECT
    status_name,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN name IS NULL                                                   THEN '01. NULL'
            WHEN nm_clean = ''                                                  THEN '02. BLANK / SPASI'
            WHEN nm_clean NOT LIKE '%[A-Z]%'                                    THEN '03. INVALID - TANPA HURUF (HANYA ANGKA/NOL/SIMBOL)'
            WHEN nm_clean IN (
                     'NA', 'N/A', 'NONE', 'NULL', 'UNKNOWN', 'TIDAK ADA', 'TIDAK DIKETAHUI',
                     'BELUM ADA', 'KOSONG', 'TEST', 'TESTING', 'DUMMY', 'XXX', 'XXXX',
                     'ANON', 'ANONIM', 'ANONYMOUS', 'NO NAME', 'NONAME', 'TANPA NAMA',
                     'NASABAH', 'CUSTOMER', 'CLIENT', 'USER', 'ADMIN',
                     'BAPAK', 'IBU', 'TUAN', 'NYONYA', 'NONA', 'MR', 'MRS', 'MISS', 'MISTER',
                     'ASDF', 'ASDFG', 'ASDFGH', 'ASDFGHJKL', 'QWERTY', 'QWER', 'ZXCV', 'ABCD', 'ABCDE'
                 )
                 OR (LEN(nm_clean) >= 2 AND REPLACE(nm_clean, LEFT(nm_clean, 1), '') = '')
                                                                                THEN '04. INVALID - DUMMY / PLACEHOLDER / KEYBOARD MASH'
            WHEN LEN(nm_clean) <= 2                                             THEN '05. SUSPECT - TERLALU PENDEK (1-2 KARAKTER)'
            WHEN nm_pad LIKE '% PT %' OR nm_pad LIKE '% PT.%' OR nm_pad LIKE '%,PT %' OR nm_pad LIKE '% PT,%'
                 OR nm_pad LIKE '% CV %' OR nm_pad LIKE '% CV.%'
                 OR nm_pad LIKE '% UD %' OR nm_pad LIKE '% UD.%'
                 OR nm_pad LIKE '% PD %' OR nm_pad LIKE '% PD.%'
                 OR nm_pad LIKE '% TBK %' OR nm_pad LIKE '% TBK.%'
                 OR nm_pad LIKE '% FIRMA %' OR nm_pad LIKE '% PERUM %' OR nm_pad LIKE '% PERUSDA %'
                 OR nm_pad LIKE '% YAYASAN %' OR nm_pad LIKE '% KOPERASI %'
                 OR nm_pad LIKE '% PERSERO %' OR nm_pad LIKE '% BANK %'
                 OR nm_pad LIKE '% PEMKAB %' OR nm_pad LIKE '% PEMKOT %' OR nm_pad LIKE '% PEMPROV %'
                 OR nm_pad LIKE '% DINAS %' OR nm_pad LIKE '% RUMAH SAKIT %' OR nm_pad LIKE '% UNIVERSITAS %'
                 OR nm_pad LIKE '% DANA PENSIUN %' OR nm_pad LIKE '% REKSA DANA %'
                 OR nm_pad LIKE '% LTD %' OR nm_pad LIKE '% PTE %' OR nm_pad LIKE '% CORP %'
                 OR nm_pad LIKE '% LLC %' OR nm_pad LIKE '% INC %' OR nm_pad LIKE '% GMBH %'
                                                                                THEN '06. SUSPECT - TERINDIKASI KORPORASI / INSTANSI'
            WHEN nm_clean LIKE '%[0-9]%'                                        THEN '07. SUSPECT - MENGANDUNG ANGKA'
            WHEN nm_clean COLLATE Latin1_General_BIN2 LIKE '%[^A-Z0-9 .,''()/-]%'
                                                                                THEN '08. SUSPECT - MENGANDUNG SIMBOL ANEH (@/_/$/#/dll)'
            ELSE                                                                     '09. VALID - NAMA INDIVIDU WAJAR'
        END AS status_name
    FROM nm_prep
) x
GROUP BY status_name
ORDER BY status_name;


-- ----------------------------------------------------------------------------
-- 3.8B. MOTHER_NAME — Validitas Nama Ibu Kandung
-- ----------------------------------------------------------------------------
WITH mn_prep AS (
    SELECT
        mother_name,
        UPPER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(name, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS nm_clean,
        UPPER(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(mother_name, CHAR(9), ' '), CHAR(10), ' '), CHAR(13), ' '), CHAR(160), ' ')))) AS mn_clean
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
)
SELECT
    status_mother_name,
    COUNT(*)                                                                    AS jumlah_baris,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        CASE
            WHEN mother_name IS NULL                                            THEN '01. NULL'
            WHEN mn_clean = ''                                                  THEN '02. BLANK / SPASI'
            WHEN mn_clean NOT LIKE '%[A-Z]%'                                    THEN '03. INVALID - TANPA HURUF (HANYA ANGKA/NOL/SIMBOL)'
            WHEN mn_clean IN (
                     'NA', 'N/A', 'NONE', 'NULL', 'UNKNOWN', 'TIDAK ADA', 'TIDAK DIKETAHUI',
                     'BELUM ADA', 'KOSONG', 'TEST', 'DUMMY', 'XXX', 'XXXX',
                     'IBU', 'MAMA', 'MAMAH', 'BUNDA', 'ORANG TUA', 'ALM', 'ALMARHUMAH',
                     'NY', 'NYONYA', 'MRS', 'MOTHER', 'MOM',
                     'ASDF', 'ASDFG', 'ASDFGHJKL', 'QWERTY', 'QWER', 'ZXCV', 'ABCD'
                 )
                 OR (LEN(mn_clean) >= 2 AND REPLACE(mn_clean, LEFT(mn_clean, 1), '') = '')
                                                                                THEN '04. INVALID - DUMMY / PLACEHOLDER (IBU/NA/XXX/dll)'
            WHEN LEN(mn_clean) <= 2                                             THEN '05. SUSPECT - TERLALU PENDEK (1-2 KARAKTER)'
            WHEN mn_clean LIKE '%[0-9]%'                                        THEN '06. SUSPECT - MENGANDUNG ANGKA'
            WHEN mn_clean COLLATE Latin1_General_BIN2 LIKE '%[^A-Z0-9 .,''()/-]%'
                                                                                THEN '07. SUSPECT - MENGANDUNG SIMBOL ANEH (@/_/$/#/dll)'
            WHEN nm_clean IS NOT NULL AND nm_clean <> '' AND mn_clean = nm_clean
                                                                                THEN '08. SUSPECT - SAMA PERSIS DENGAN NAMA NASABAH'
            ELSE                                                                     '09. VALID - NAMA IBU WAJAR'
        END AS status_mother_name
    FROM mn_prep
) x
GROUP BY status_mother_name
ORDER BY status_mother_name;


-- 3.8C. MOTHER_NAME — Top 20 Nilai Paling Sering Muncul (deteksi nilai default/dummy)
SELECT TOP 20
    UPPER(LTRIM(RTRIM(REPLACE(mother_name, CHAR(160), ' '))))                   AS mother_name_clean,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE mother_name IS NOT NULL AND LTRIM(RTRIM(REPLACE(mother_name, CHAR(160), ' '))) <> ''
GROUP BY UPPER(LTRIM(RTRIM(REPLACE(mother_name, CHAR(160), ' '))))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


/* ============================================================================
   BAGIAN 4: POTENSI DUPLIKAT ANTAR-CIF (KESIAPAN DEDUP)
   Menghitung berapa banyak identifier VALID yang dipakai oleh >1 CIF berbeda.
   ============================================================================ */

-- 4A. Shared KTP (16 digit valid) antar CIF berbeda
SELECT
    'KTP (16 digit valid)'                                                      AS identifier,
    COUNT(*)                                                                    AS jumlah_nilai_dipakai_lebih_dari_1_cif,
    COALESCE(SUM(cif_cnt), 0)                                                   AS total_cif_terlibat,
    COALESCE(MAX(cif_cnt), 0)                                                   AS max_cif_per_nilai
FROM (
    SELECT ktp_clean, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT
            LTRIM(RTRIM(REPLACE(cif, CHAR(160), ' '))) AS cif_clean,
            REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(ktp, CHAR(160), ' '))), ' ', ''), '-', ''), '.', '') AS ktp_clean
    ) a
    WHERE cif_clean IS NOT NULL AND cif_clean <> ''
      AND LEN(ktp_clean) = 16 AND ktp_clean NOT LIKE '%[^0-9]%'
      AND REPLACE(ktp_clean, LEFT(ktp_clean, 1), '') <> ''
      AND RIGHT(ktp_clean, 4) <> '0000'
      AND ktp_clean NOT IN ('1234567890123456', '0123456789012345', '9876543210987654')
    GROUP BY ktp_clean
    HAVING COUNT(DISTINCT cif_clean) > 1
) t

UNION ALL

-- 4B. Shared SID (15 char individu IDD/IDF valid) antar CIF berbeda
SELECT
    'SID (IDD/IDF 15 char valid)'                                               AS identifier,
    COUNT(*),
    COALESCE(SUM(cif_cnt), 0),
    COALESCE(MAX(cif_cnt), 0)
FROM (
    SELECT sid_clean, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT
            LTRIM(RTRIM(REPLACE(cif, CHAR(160), ' '))) AS cif_clean,
            UPPER(LTRIM(RTRIM(REPLACE(sid, CHAR(160), ' ')))) AS sid_clean
    ) a
    WHERE cif_clean IS NOT NULL AND cif_clean <> ''
      AND LEN(sid_clean) = 15
      AND LEFT(sid_clean, 3) IN ('IDD', 'IDF')
      AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
      AND REPLACE(SUBSTRING(sid_clean, 4, 12), SUBSTRING(sid_clean, 4, 1), '') <> ''
    GROUP BY sid_clean
    HAVING COUNT(DISTINCT cif_clean) > 1
) t

UNION ALL

-- 4C. Shared NPWP (15/16 digit valid, non-zero & non-dummy) antar CIF berbeda
SELECT
    'NPWP (15/16 digit valid)'                                                  AS identifier,
    COUNT(*),
    COALESCE(SUM(cif_cnt), 0),
    COALESCE(MAX(cif_cnt), 0)
FROM (
    SELECT npwp_clean, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT
            LTRIM(RTRIM(REPLACE(cif, CHAR(160), ' '))) AS cif_clean,
            REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(npwp, CHAR(160), ' '))), '.', ''), '-', ''), ' ', '') AS npwp_clean
    ) a
    WHERE cif_clean IS NOT NULL AND cif_clean <> ''
      AND LEN(npwp_clean) IN (15, 16) AND npwp_clean NOT LIKE '%[^0-9]%'
      AND npwp_clean NOT LIKE '00%'
      AND SUBSTRING(npwp_clean, 3, 6) <> '000000'
      AND REPLACE(npwp_clean, LEFT(npwp_clean, 1), '') <> ''
      AND npwp_clean NOT IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
    GROUP BY npwp_clean
    HAVING COUNT(DISTINCT cif_clean) > 1
) t

UNION ALL

-- 4D. Shared HP (Indonesia 08xx valid normalisasi, non-dummy) antar CIF berbeda
SELECT
    'HP (08xx valid normalisasi)'                                               AS identifier,
    COUNT(*),
    COALESCE(SUM(cif_cnt), 0),
    COALESCE(MAX(cif_cnt), 0)
FROM (
    SELECT hp_norm, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT
            LTRIM(RTRIM(REPLACE(cif, CHAR(160), ' '))) AS cif_clean,
            REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(hp, CHAR(160), ' '))), ' ', ''), '-', ''), '(', ''), ')', ''), '.', '') AS hp_s
    ) a
    CROSS APPLY (
        SELECT
            CASE
                WHEN a.hp_s LIKE '+628%' THEN '0' + SUBSTRING(REPLACE(a.hp_s, '+', ''), 3, 50)
                WHEN a.hp_s LIKE '628%'  THEN '0' + SUBSTRING(a.hp_s, 3, 50)
                WHEN a.hp_s LIKE '08%'   THEN a.hp_s
                ELSE ''
            END AS hp_norm
    ) b
    WHERE cif_clean IS NOT NULL AND cif_clean <> ''
      AND LEN(hp_norm) BETWEEN 10 AND 14
      AND hp_norm NOT LIKE '%[^0-9]%'
      AND LEFT(hp_norm, 3) IN ('081', '082', '083', '085', '087', '088', '089')
      AND SUBSTRING(hp_norm, 4, 1) <> '0'
      AND REPLACE(SUBSTRING(hp_norm, 5, 50), SUBSTRING(hp_norm, 5, 1), '') <> ''
      AND REPLACE(SUBSTRING(hp_norm, 3, 50), SUBSTRING(hp_norm, 3, 2), '') <> ''
      AND hp_norm NOT IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
    GROUP BY hp_norm
    HAVING COUNT(DISTINCT cif_clean) > 1
) t

UNION ALL

-- 4E. Shared Email (format dasar valid) antar CIF berbeda
SELECT
    'EMAIL (format dasar valid)'                                                AS identifier,
    COUNT(*),
    COALESCE(SUM(cif_cnt), 0),
    COALESCE(MAX(cif_cnt), 0)
FROM (
    SELECT em_clean, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT
            LTRIM(RTRIM(REPLACE(cif, CHAR(160), ' '))) AS cif_clean,
            LOWER(LTRIM(RTRIM(REPLACE(email, CHAR(160), ' ')))) AS em_clean
    ) a
    WHERE cif_clean IS NOT NULL AND cif_clean <> ''
      AND em_clean LIKE '%_@%_.__%'
      AND em_clean NOT LIKE '% %'
      AND (LEN(em_clean) - LEN(REPLACE(em_clean, '@', ''))) = 1
      AND em_clean NOT LIKE 'noemail@%'
      AND em_clean NOT LIKE 'tidakada@%'
      AND em_clean NOT LIKE 'test@%'
      AND em_clean NOT LIKE 'dummy@%'
    GROUP BY em_clean
    HAVING COUNT(DISTINCT cif_clean) > 1
) t

UNION ALL

-- 4F. Shared (NAME + BIRTHDATE) antar CIF berbeda
SELECT
    'NAME + BIRTHDATE (exact)'                                                  AS identifier,
    COUNT(*),
    COALESCE(SUM(cif_cnt), 0),
    COALESCE(MAX(cif_cnt), 0)
FROM (
    SELECT nm_clean, birthdate, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    CROSS APPLY (
        SELECT
            LTRIM(RTRIM(REPLACE(cif, CHAR(160), ' '))) AS cif_clean,
            UPPER(LTRIM(RTRIM(REPLACE(name, CHAR(160), ' ')))) AS nm_clean
    ) a
    WHERE cif_clean IS NOT NULL AND cif_clean <> ''
      AND nm_clean IS NOT NULL AND LEN(nm_clean) > 2
      AND birthdate IS NOT NULL AND birthdate > '1901-01-01' AND birthdate <= CAST(GETDATE() AS DATE)
    GROUP BY nm_clean, birthdate
    HAVING COUNT(DISTINCT cif_clean) > 1
) t;


/* ============================================================================
   BAGIAN 5: SAMPEL NILAI BERMASALAH (JALANKAN SELEKTIF UNTUK INSPEKSI)
   ============================================================================ */

-- 5A. Sampel HP Bermasalah (Top 30 nilai unik bermasalah terbanyak)
SELECT TOP 30
    hp                                                                          AS sample_hp_invalid,
    COUNT(*)                                                                    AS jumlah_baris
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(hp, CHAR(160), ' '))), ' ', ''), '-', ''), '(', ''), ')', ''), '.', '') AS hp_s
) a
CROSS APPLY (
    SELECT REPLACE(a.hp_s, '+', '') AS hp_d
) b
CROSS APPLY (
    SELECT CASE
        WHEN a.hp_s LIKE '+628%' THEN '0' + SUBSTRING(b.hp_d, 3, 50)
        WHEN a.hp_s LIKE '628%'  THEN '0' + SUBSTRING(b.hp_d, 3, 50)
        WHEN a.hp_s LIKE '08%'   THEN b.hp_d
        ELSE ''
    END AS hp_norm
) c
WHERE hp IS NOT NULL AND LTRIM(RTRIM(REPLACE(hp, CHAR(160), ' '))) <> ''
  AND NOT (
      c.hp_norm <> ''
      AND b.hp_d NOT LIKE '%[^0-9]%'
      AND CHARINDEX('+', a.hp_s, 2) = 0
      AND LEN(c.hp_norm) BETWEEN 10 AND 14
      AND LEFT(c.hp_norm, 3) IN ('081', '082', '083', '085', '087', '088', '089')
      AND SUBSTRING(c.hp_norm, 4, 1) <> '0'
      AND REPLACE(SUBSTRING(c.hp_norm, 5, 50), SUBSTRING(c.hp_norm, 5, 1), '') <> ''
      AND REPLACE(SUBSTRING(c.hp_norm, 3, 50), SUBSTRING(c.hp_norm, 3, 2), '') <> ''
      AND c.hp_norm NOT IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
  )
GROUP BY hp
ORDER BY jumlah_baris DESC;


-- 5B. Sampel EMAIL Bermasalah (Top 30 nilai unik bermasalah terbanyak)
SELECT TOP 30
    email                                                                       AS sample_email_invalid,
    COUNT(*)                                                                    AS jumlah_baris
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT LOWER(LTRIM(RTRIM(REPLACE(email, CHAR(160), ' ')))) AS e
) a
WHERE email IS NOT NULL AND a.e <> ''
  AND (
      (LEN(a.e) - LEN(REPLACE(a.e, '@', ''))) <> 1
      OR a.e LIKE '% %'
      OR a.e LIKE '%[,;]%'
      OR a.e COLLATE Latin1_General_BIN2 LIKE '%[^a-z0-9._%+@-]%'
      OR a.e NOT LIKE '%_@%_.__%'
      OR a.e LIKE '%..%'
      OR a.e LIKE '%.-%'
      OR a.e LIKE '%-.%'
  )
GROUP BY email
ORDER BY jumlah_baris DESC;


-- 5C. Sampel NPWP Bermasalah / All-Zero / WP Badan (Top 30 nilai unik terbanyak)
SELECT TOP 30
    npwp                                                                        AS sample_npwp_invalid,
    COUNT(*)                                                                    AS jumlah_baris
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(npwp, CHAR(160), ' '))), '.', ''), '-', ''), ' ', '') AS n_s
) a
WHERE npwp IS NOT NULL AND LTRIM(RTRIM(REPLACE(npwp, CHAR(160), ' '))) <> ''
  AND (
      a.n_s = ''
      OR a.n_s NOT LIKE '%[^0]%'
      OR a.n_s LIKE '%[^0-9]%'
      OR LEN(a.n_s) NOT IN (15, 16)
      OR LEFT(a.n_s, 2) IN ('00', '01', '02', '03')
      OR SUBSTRING(a.n_s, 3, 6) = '000000'
      OR (LEN(a.n_s) = 15 AND SUBSTRING(a.n_s, 10, 3) = '000')
      OR (LEN(a.n_s) >= 2 AND REPLACE(a.n_s, LEFT(a.n_s, 1), '') = '')
      OR a.n_s IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
  )
GROUP BY npwp
ORDER BY jumlah_baris DESC;


-- 5D. Sampel KTP Bermasalah (Top 30 nilai unik bermasalah terbanyak)
SELECT TOP 30
    ktp                                                                         AS sample_ktp_invalid,
    COUNT(*)                                                                    AS jumlah_baris
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(REPLACE(ktp, CHAR(160), ' '))), ' ', ''), '-', ''), '.', '') AS k_s
) a
WHERE ktp IS NOT NULL AND LTRIM(RTRIM(REPLACE(ktp, CHAR(160), ' '))) <> ''
  AND (
      a.k_s = ''
      OR LEN(a.k_s) <> 16
      OR a.k_s LIKE '%[^0-9]%'
      OR a.k_s NOT LIKE '%[^0]%'
      OR (LEN(a.k_s) >= 2 AND REPLACE(a.k_s, LEFT(a.k_s, 1), '') = '')
      OR RIGHT(a.k_s, 4) = '0000'
      OR LEFT(a.k_s, 2) NOT IN (
             '11','12','13','14','15','16','17','18','19','21',
             '31','32','33','34','35','36','51','52','53',
             '61','62','63','64','65','71','72','73','74','75','76',
             '81','82','91','92','93','94','95','96'
         )
  )
GROUP BY ktp
ORDER BY jumlah_baris DESC;


-- 5E. Sampel SID Bermasalah / Non-Individu (Top 30 nilai unik terbanyak)
SELECT TOP 30
    sid                                                                         AS sample_sid_invalid,
    COUNT(*)                                                                    AS jumlah_baris
FROM dbo.NAMA_TABEL WITH (NOLOCK)
CROSS APPLY (
    SELECT UPPER(LTRIM(RTRIM(REPLACE(sid, CHAR(160), ' ')))) AS s_c
) a
WHERE sid IS NOT NULL AND a.s_c <> ''
  AND NOT (
      LEN(a.s_c) = 15
      AND LEFT(a.s_c, 3) IN ('IDD', 'IDF')
      AND a.s_c LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
      AND REPLACE(SUBSTRING(a.s_c, 4, 12), SUBSTRING(a.s_c, 4, 1), '') <> ''
      AND TRY_CAST(SUBSTRING(a.s_c, 4, 2) AS INT) BETWEEN 1 AND 31
      AND TRY_CAST(SUBSTRING(a.s_c, 6, 2) AS INT) BETWEEN 1 AND 12
  )
GROUP BY sid
ORDER BY jumlah_baris DESC;
