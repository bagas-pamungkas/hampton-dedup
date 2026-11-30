/* ============================================================================
   SCRIPT DATA PROFILING & VALIDASI KUALITAS DATA NASABAH INDIVIDU (SSMS) - v2
   ============================================================================
   Target skala : ~1.3 juta baris
   Optimasi     : 100% pure VARCHAR (tanpa konversi NVARCHAR), TRANSLATE() 1-pass,
                  materialisasi hasil parsing via GROUP BY, dan tanpa CROSS APPLY.
   Hak akses    : 100% READ-ONLY (pure SELECT, tanpa #temp table / DDL / DML)
   Kompatibilitas: SQL Server 2017 / 2019 / 2022 (mendukung UTF-8 & Latin1)

   CARA PAKAI DI SSMS:
   1. Tekan Ctrl + H (Find & Replace).
   2. Ganti semua:  dbo.NAMA_TABEL
      dengan nama schema.tabel asli Anda (contoh: dbo.tb_nasabah).
   3. Blok/sorot per bagian lalu tekan F5.

   CATATAN PRIVASI (PII):
   - Bagian 1, 2, 3.1, 3.2A, 3.3A, 3.4A, 3.4B, 3.5A, 3.5B, 3.6, 3.7A, 3.7B,
     3.7C, 3.8A, 3.8B, dan Bagian 4 = 100% AGREGAT (tidak menampilkan data mentah).
   - Bagian 3.2B, 3.3B, 3.4C, 3.8C, dan Bagian 5 menampilkan sampel nilai mentah;
     SKIP bagian tersebut jika kebijakan melarang menampilkan PII di layar.
   ============================================================================ */


/* ============================================================================
   BAGIAN 1: RINGKASAN POPULASI & ANALISIS MULTI-ROW CIF
   ============================================================================ */

-- 1A. Ringkasan Populasi Baris vs CIF Unik
WITH cif_raw AS (
    SELECT
        LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS cif_clean,
        COUNT(*) AS cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    GROUP BY LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))
)
SELECT
    SUM(cnt)                                                                AS total_rows,
    COALESCE(SUM(CASE WHEN cif_clean IS NULL OR cif_clean = '' THEN cnt ELSE 0 END), 0) AS cif_null_or_blank_rows,
    SUM(CASE WHEN cif_clean IS NOT NULL AND cif_clean <> '' THEN 1 ELSE 0 END)          AS distinct_cif,
    CAST(1.0 * SUM(cnt) / NULLIF(SUM(CASE WHEN cif_clean IS NOT NULL AND cif_clean <> '' THEN 1 ELSE 0 END), 0) AS DECIMAL(10, 2)) AS avg_rows_per_cif
FROM cif_raw;


-- 1B. Distribusi Jumlah Baris per CIF (1 row, 2 rows, dst.)
WITH cif_counts AS (
    SELECT
        LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS cif_clean,
        COUNT(*) AS row_cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE cif IS NOT NULL
      AND LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) <> ''
    GROUP BY LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))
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
WITH per_cif AS (
    SELECT
        LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))  AS cif_clean,
        COUNT(*) AS row_cnt,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(name))), ''))               AS dist_name,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(sex))), ''))                AS dist_sex,
        COUNT(DISTINCT birthdate)                                           AS dist_birthdate,
        COUNT(DISTINCT NULLIF(REPLACE(TRANSLATE(ktp, ' -.', '   '), ' ', ''), '')) AS dist_ktp,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(sid))), ''))                AS dist_sid,
        COUNT(DISTINCT NULLIF(REPLACE(TRANSLATE(npwp, ' -.', '   '), ' ', ''), '')) AS dist_npwp,
        COUNT(DISTINCT NULLIF(UPPER(LTRIM(RTRIM(mother_name))), ''))        AS dist_mother_name,
        COUNT(DISTINCT NULLIF(REPLACE(TRANSLATE(hp, ' -().', '     '), ' ', ''), '')) AS dist_hp,
        COUNT(DISTINCT NULLIF(LOWER(LTRIM(RTRIM(email))), ''))              AS dist_email
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE cif IS NOT NULL
      AND LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) <> ''
    GROUP BY LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))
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
        SUM(CASE WHEN cif IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(cif, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS cif_blank,

        SUM(CASE WHEN name IS NULL THEN 1 ELSE 0 END) AS name_null,
        SUM(CASE WHEN name IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(name, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS name_blank,

        SUM(CASE WHEN sex IS NULL THEN 1 ELSE 0 END) AS sex_null,
        SUM(CASE WHEN sex IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(sex, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS sex_blank,

        SUM(CASE WHEN birthdate IS NULL THEN 1 ELSE 0 END) AS birthdate_null,
        0 AS birthdate_blank,

        SUM(CASE WHEN ktp IS NULL THEN 1 ELSE 0 END) AS ktp_null,
        SUM(CASE WHEN ktp IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(ktp, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS ktp_blank,

        SUM(CASE WHEN sid IS NULL THEN 1 ELSE 0 END) AS sid_null,
        SUM(CASE WHEN sid IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(sid, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS sid_blank,

        SUM(CASE WHEN npwp IS NULL THEN 1 ELSE 0 END) AS npwp_null,
        SUM(CASE WHEN npwp IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(npwp, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS npwp_blank,

        SUM(CASE WHEN mother_name IS NULL THEN 1 ELSE 0 END) AS mother_name_null,
        SUM(CASE WHEN mother_name IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(mother_name, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS mother_name_blank,

        SUM(CASE WHEN hp IS NULL THEN 1 ELSE 0 END) AS hp_null,
        SUM(CASE WHEN hp IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(hp, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS hp_blank,

        SUM(CASE WHEN email IS NULL THEN 1 ELSE 0 END) AS email_null,
        SUM(CASE WHEN email IS NOT NULL AND LTRIM(RTRIM(TRANSLATE(email, CHAR(9)+CHAR(10)+CHAR(13), '   '))) = '' THEN 1 ELSE 0 END) AS email_blank
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
)
SELECT
    col_name,
    total_rows,
    null_cnt,
    CAST(100.0 * null_cnt / NULLIF(total_rows, 0) AS DECIMAL(6, 2)) AS null_pct,
    blank_cnt,
    CAST(100.0 * blank_cnt / NULLIF(total_rows, 0) AS DECIMAL(6, 2)) AS blank_pct,
    total_rows - null_cnt - blank_cnt AS populated_cnt,
    CAST(100.0 * (total_rows - null_cnt - blank_cnt) / NULLIF(total_rows, 0) AS DECIMAL(6, 2)) AS populated_pct
FROM (
    SELECT 1  AS ord, 'cif'         AS col_name, total_rows, cif_null         AS null_cnt, cif_blank         AS blank_cnt FROM agg UNION ALL
    SELECT 2  AS ord, 'name'        AS col_name, total_rows, name_null        AS null_cnt, name_blank        AS blank_cnt FROM agg UNION ALL
    SELECT 3  AS ord, 'sex'         AS col_name, total_rows, sex_null         AS null_cnt, sex_blank         AS blank_cnt FROM agg UNION ALL
    SELECT 4  AS ord, 'birthdate'   AS col_name, total_rows, birthdate_null   AS null_cnt, birthdate_blank   AS blank_cnt FROM agg UNION ALL
    SELECT 5  AS ord, 'ktp'         AS col_name, total_rows, ktp_null         AS null_cnt, ktp_blank         AS blank_cnt FROM agg UNION ALL
    SELECT 6  AS ord, 'sid'         AS col_name, total_rows, sid_null         AS null_cnt, sid_blank         AS blank_cnt FROM agg UNION ALL
    SELECT 7  AS ord, 'npwp'        AS col_name, total_rows, npwp_null        AS null_cnt, npwp_blank        AS blank_cnt FROM agg UNION ALL
    SELECT 8  AS ord, 'mother_name' AS col_name, total_rows, mother_name_null AS null_cnt, mother_name_blank AS blank_cnt FROM agg UNION ALL
    SELECT 9  AS ord, 'hp'          AS col_name, total_rows, hp_null          AS null_cnt, hp_blank          AS blank_cnt FROM agg UNION ALL
    SELECT 10 AS ord, 'email'       AS col_name, total_rows, email_null       AS null_cnt, email_blank       AS blank_cnt FROM agg
) v
ORDER BY ord;


/* ============================================================================
   BAGIAN 3: VALIDASI & KOMPOSISI DETAIL PER KOLOM
   ============================================================================ */

-- ----------------------------------------------------------------------------
-- 3.1. SEX — Distribusi Nilai Mentah (Ekspektasi Valid: 'M' dan 'F')
-- ----------------------------------------------------------------------------
SELECT
    CASE
        WHEN sex IS NULL                                                        THEN 'NULL'
        WHEN LTRIM(RTRIM(sex)) = ''                                             THEN 'BLANK / SPASI'
        WHEN sex COLLATE Latin1_General_BIN2 IN ('M', 'F')                      THEN 'VALID (M/F)'
        WHEN UPPER(LTRIM(RTRIM(sex))) IN ('M', 'F')                             THEN 'PERLU CLEANUP (lowercase / spasi)'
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
        WHEN LTRIM(RTRIM(sex)) = ''                                             THEN 'BLANK / SPASI'
        WHEN sex COLLATE Latin1_General_BIN2 IN ('M', 'F')                      THEN 'VALID (M/F)'
        WHEN UPPER(LTRIM(RTRIM(sex))) IN ('M', 'F')                             THEN 'PERLU CLEANUP (lowercase / spasi)'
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
        COUNT(*) AS cnt,
        CASE
            WHEN birthdate IS NULL THEN NULL
            ELSE (CONVERT(INT, CONVERT(CHAR(8), GETDATE(), 112))
                - CONVERT(INT, CONVERT(CHAR(8), birthdate, 112))) / 10000
        END AS umur
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    GROUP BY birthdate
)
SELECT
    status_birthdate,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total,
    MIN(birthdate)                                                              AS min_date,
    MAX(birthdate)                                                              AS max_date
FROM (
    SELECT
        birthdate,
        cnt,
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


-- 3.2B. [PII-RINGAN] BIRTHDATE — Top 20 Tanggal Lahir Paling Sering Muncul
SELECT TOP 20
    birthdate,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE birthdate IS NOT NULL
GROUP BY birthdate
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.3A. HP — Validitas Nomor HP (v2: Materialized via GROUP BY + Fast Guards)
-- ----------------------------------------------------------------------------
WITH hp_parsed AS (
    SELECT
        hp_trim,
        hp_s,
        hp_d,
        hp_norm,
        COUNT(*) AS cnt
    FROM (
        SELECT
            hp_trim,
            hp_s,
            REPLACE(hp_s, '+', '') AS hp_d,
            CASE
                WHEN hp_s LIKE '+628%' THEN '0' + SUBSTRING(hp_s, 4, 50)
                WHEN hp_s LIKE '628%'  THEN '0' + SUBSTRING(hp_s, 3, 50)
                WHEN hp_s LIKE '08%'   THEN hp_s
                ELSE ''
            END AS hp_norm
        FROM (
            SELECT
                LTRIM(RTRIM(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                  AS hp_trim,
                REPLACE(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13) + '-().', '       '), ' ', '') AS hp_s
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
        ) t1
    ) t2
    GROUP BY hp_trim, hp_s, hp_d, hp_norm
)
SELECT
    status_hp,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN hp_trim IS NULL                                                THEN '01. NULL'
            WHEN hp_trim = ''                                                   THEN '02. BLANK / SPASI'
            WHEN hp_d = ''                                                      THEN '05. INVALID - DUMMY / TEKS PLACEHOLDER'
            WHEN LEFT(hp_d, 1) = '0' AND hp_d NOT LIKE '%[^0]%'                 THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(hp_d) >= 2 AND LEFT(hp_d, 1) = RIGHT(hp_d, 1)
                 AND REPLACE(hp_d, LEFT(hp_d, 1), '') = ''                      THEN '04. INVALID - ANGKA BERULANG (1111.../8888.../9999...)'
            WHEN UPPER(hp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'NO HP', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR (LEN(hp_trim) >= 2 AND LEFT(hp_trim, 1) = RIGHT(hp_trim, 1) AND REPLACE(hp_trim, LEFT(hp_trim, 1), '') = '')
                                                                                THEN '05. INVALID - DUMMY / TEKS PLACEHOLDER'
            WHEN hp_trim LIKE '%[/,;]%'                                         THEN '06. INVALID - MULTIPLE NOMOR DALAM 1 CELL'
            WHEN hp_trim LIKE '%[0-9][Ee][+-][0-9]%'                            THEN '07. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN hp_d LIKE '%[^0-9]%' OR CHARINDEX('+', hp_s, 2) > 0            THEN '08. INVALID - MENGANDUNG HURUF / SIMBOL ANEH'
            WHEN LEN(hp_d) < 9                                                  THEN '10. INVALID - TERLALU PENDEK (< 9 DIGIT)'
            WHEN LEN(hp_d) > 15                                                 THEN '11. INVALID - TERLALU PANJANG (> 15 DIGIT)'
            WHEN (hp_s LIKE '+6208%' OR hp_s LIKE '6208%' OR hp_s LIKE '00628%')
                                                                                THEN '13. SUSPECT - FORMAT +6208 / 6208 / 00628 (KELEBIHAN 0 / PERLU NORMALISASI)'
            WHEN hp_s LIKE '8%' AND LEN(hp_d) BETWEEN 9 AND 13                  THEN '14. SUSPECT - KURANG ANGKA 0 DI DEPAN (diawali 8, mis. 812...)'
            WHEN hp_s LIKE '0%' AND hp_s NOT LIKE '08%'                         THEN '15. SUSPECT - TELEPON RUMAH / LANDLINE (021/022/dll)'
            WHEN hp_norm = ''                                                   THEN '16. SUSPECT - NOMOR LUAR NEGERI / PREFIX LAIN'
            WHEN LEN(hp_norm) < 10                                              THEN '10. INVALID - TERLALU PENDEK (< 9 DIGIT / < 10 DIGIT 08xx)'
            WHEN LEN(hp_norm) > 14                                              THEN '11. INVALID - TERLALU PANJANG (> 14 DIGIT 08xx)'
            WHEN (SUBSTRING(hp_norm, 5, 1) = RIGHT(hp_norm, 1)
                  AND REPLACE(SUBSTRING(hp_norm, 5, 50), SUBSTRING(hp_norm, 5, 1), '') = '')
                 OR (SUBSTRING(hp_norm, 3, 2) = RIGHT(hp_norm, 2)
                     AND REPLACE(SUBSTRING(hp_norm, 3, 50), SUBSTRING(hp_norm, 3, 2), '') = '')
                 OR hp_norm IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
                                                                                THEN '09. INVALID - POLA HP DUMMY (08000.../0812000.../08121212.../08123456789)'
            WHEN LEFT(hp_norm, 3) NOT IN ('081', '082', '083', '085', '087', '088', '089')
                 OR SUBSTRING(hp_norm, 4, 1) = '0'                              THEN '12. INVALID - PREFIX OPERATOR TIDAK TERDAFTAR (080x/084x/086x/08x0)'
            ELSE                                                                     '17. VALID - HP INDONESIA (08xx / 628xx / +628xx, 10-14 DIGIT)'
        END AS status_hp
    FROM hp_parsed
) x
GROUP BY status_hp
ORDER BY status_hp;


-- 3.3B. [PII - SKIP JIKA KETAT] HP — Top 20 Nomor HP di Banyak CIF
SELECT TOP 20
    LTRIM(RTRIM(hp))                                                            AS hp_raw,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE hp IS NOT NULL AND LTRIM(RTRIM(hp)) <> ''
GROUP BY LTRIM(RTRIM(hp))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.4A. EMAIL — Validitas Format Email, Dummy, Typo Domain, & Disposable (v2: FAST)
-- ----------------------------------------------------------------------------
WITH em_parsed AS (
    SELECT
        e,
        local_part,
        domain_part,
        COUNT(*) AS cnt
    FROM (
        SELECT
            e,
            LEFT(e, CASE WHEN at_pos > 1 THEN at_pos - 1 ELSE 0 END)           AS local_part,
            CASE WHEN at_pos > 0 THEN SUBSTRING(e, at_pos + 1, 100) ELSE '' END AS domain_part
        FROM (
            SELECT
                e,
                CHARINDEX('@', e) AS at_pos
            FROM (
                SELECT LOWER(LTRIM(RTRIM(TRANSLATE(email, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS e
                FROM dbo.NAMA_TABEL WITH (NOLOCK)
            ) t1
        ) t2
    ) t3
    GROUP BY e, local_part, domain_part
)
SELECT
    status_email,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN e IS NULL                                                      THEN '01. NULL'
            WHEN e = ''                                                         THEN '02. BLANK / SPASI'
            WHEN LEFT(e, 1) = '0' AND e NOT LIKE '%[^0]%'                       THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(e) >= 2 AND LEFT(e, 1) = RIGHT(e, 1) AND REPLACE(e, LEFT(e, 1), '') = ''
                                                                                THEN '04. INVALID - KARAKTER BERULANG (---- / xxxx)'
            WHEN e IN ('-', '.', 'na', 'n/a', 'none', 'null', 'tidak ada', 'tidakada', 'noemail', 'no email', 'belum ada', 'belumada', 'kosong', 'xxx', 'test', 'dummy')
                 OR local_part IN ('noemail', 'no_email', 'no-email', 'nomail', 'no_mail', 'tanpaemail', 'none', 'null', 'na', 'tidakada', 'tidak_ada', 'tidak-ada', 'belumada', 'belum_ada', 'belum-ada', 'kosong', 'test', 'testing', 'dummy', 'xxx', 'xxxx', '0000', '00000', 'abc', 'abcd', 'asdf', 'qwerty', '123', '1234', '12345', '123456', 'anonim')
                 OR domain_part IN ('test.com', 'dummy.com', 'example.com', 'noemail.com', 'none.com', 'na.com', 'xxx.com', 'a.com', 'b.c', 'abc.com', 'xyz.com')
                 OR (LEN(local_part) = 1 AND CHARINDEX('.', domain_part) = 2)
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN e LIKE '%[,;]%' OR CHARINDEX('@', domain_part) > 0             THEN '06. INVALID - MULTIPLE EMAIL DALAM 1 CELL'
            WHEN e LIKE '% %'                                                   THEN '07. INVALID - MENGANDUNG SPASI'
            WHEN local_part = ''
                 OR domain_part = ''
                 OR CHARINDEX('.', domain_part) = 0
                 OR e LIKE '%[^a-z0-9._%+@-]%'
                 OR LEFT(local_part, 1) = '.' OR RIGHT(local_part, 1) = '.'
                 OR local_part LIKE '%..%'
                 OR LEFT(domain_part, 1) IN ('.', '-') OR RIGHT(domain_part, 1) IN ('.', '-')
                 OR domain_part LIKE '%..%'
                 OR domain_part LIKE '%.-%'
                 OR domain_part LIKE '%-.%'
                 OR domain_part IN ('co.id', 'or.id', 'ac.id', 'go.id', 'net.id', 'web.id', 'sch.id', 'biz.id', 'my.id', 'com.sg', 'co.uk')
                 OR CHARINDEX('.', REVERSE(domain_part)) <= 2
                 OR LEFT(REVERSE(domain_part), CASE WHEN CHARINDEX('.', REVERSE(domain_part)) > 1 THEN CHARINDEX('.', REVERSE(domain_part)) - 1 ELSE 0 END) LIKE '%[^a-z]%'
                                                                                THEN '08. INVALID - FORMAT EMAIL TIDAK VALID'
            WHEN domain_part IN ('gmail.com', 'yahoo.com', 'yahoo.co.id', 'hotmail.com', 'outlook.com', 'icloud.com', 'ymail.com', 'live.com', 'email.com', 'mail.com')
                                                                                THEN '11. VALID - FORMAT EMAIL STANDAR'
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
    FROM em_parsed
) x
GROUP BY status_email
ORDER BY status_email;


-- 3.4B. EMAIL — Top 25 Domain Email (hanya nama domain, bukan alamat email penuh)
SELECT TOP 25
    SUBSTRING(e, CHARINDEX('@', e) + 1, 100)                                    AS domain_email,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM (
    SELECT
        cif,
        LOWER(LTRIM(RTRIM(TRANSLATE(email, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS e
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE email IS NOT NULL
) t
WHERE CHARINDEX('@', e) > 1
GROUP BY SUBSTRING(e, CHARINDEX('@', e) + 1, 100)
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- 3.4C. [PII - SKIP JIKA KETAT] EMAIL — Top 20 Alamat Email di Banyak CIF
SELECT TOP 20
    LOWER(LTRIM(RTRIM(email)))                                                  AS email_clean,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE email IS NOT NULL AND LTRIM(RTRIM(email)) <> ''
GROUP BY LOWER(LTRIM(RTRIM(email)))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


-- ----------------------------------------------------------------------------
-- 3.5A. KTP (NIK) — Validitas 16 Digit, 38 Provinsi Kemendagri, & Kalender (v2: FAST)
-- ----------------------------------------------------------------------------
WITH ktp_parsed AS (
    SELECT
        ktp_trim,
        ktp_s,
        nik_dd,
        nik_mm,
        nik_yy,
        COUNT(*) AS cnt
    FROM (
        SELECT
            ktp_trim,
            ktp_s,
            CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 7, 2) AS INT) END  AS nik_dd,
            CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 9, 2) AS INT) END  AS nik_mm,
            CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 11, 2) AS INT) END AS nik_yy
        FROM (
            SELECT
                LTRIM(RTRIM(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))             AS ktp_trim,
                REPLACE(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '') AS ktp_s
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
        ) t1
    ) t2
    GROUP BY ktp_trim, ktp_s, nik_dd, nik_mm, nik_yy
)
SELECT
    status_ktp,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN ktp_trim IS NULL                                               THEN '01. NULL'
            WHEN ktp_trim = ''                                                  THEN '02. BLANK / SPASI'
            WHEN ktp_s = ''                                                     THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN LEFT(ktp_s, 1) = '0' AND ktp_s NOT LIKE '%[^0]%'               THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(ktp_s) >= 2 AND LEFT(ktp_s, 1) = RIGHT(ktp_s, 1)
                 AND REPLACE(ktp_s, LEFT(ktp_s, 1), '') = ''                    THEN '04. INVALID - ANGKA BERULANG (1111.../9999...)'
            WHEN UPPER(ktp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR ktp_s IN ('1234567890123456', '0123456789012345', '9876543210987654')
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN ktp_trim LIKE '%[0-9][Ee][+-][0-9]%'                           THEN '06. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN ktp_s LIKE '%[^0-9]%'                                          THEN '07. INVALID - MENGANDUNG HURUF / SIMBOL LAIN'
            WHEN LEN(ktp_s) < 16                                                THEN '08. INVALID - KURANG DARI 16 DIGIT'
            WHEN LEN(ktp_s) > 16                                                THEN '09. INVALID - LEBIH DARI 16 DIGIT'
            WHEN LEFT(ktp_s, 2) NOT IN (
                     '11','12','13','14','15','16','17','18','19','21',
                     '31','32','33','34','35','36',
                     '51','52','53',
                     '61','62','63','64','65',
                     '71','72','73','74','75','76',
                     '81','82',
                     '91','92','93','94','95','96'
                 )
                 OR SUBSTRING(ktp_s, 3, 2) = '00'
                 OR SUBSTRING(ktp_s, 5, 2) = '00'
                 OR NOT ((nik_dd BETWEEN 1 AND 31) OR (nik_dd BETWEEN 41 AND 71))
                 OR NOT (nik_mm BETWEEN 1 AND 12)
                 OR (nik_mm IN (4, 6, 9, 11) AND (CASE WHEN nik_dd > 40 THEN nik_dd - 40 ELSE nik_dd END) > 30)
                 OR (nik_mm = 2 AND (CASE WHEN nik_dd > 40 THEN nik_dd - 40 ELSE nik_dd END) > 29)
                 OR (nik_mm = 2 AND (CASE WHEN nik_dd > 40 THEN nik_dd - 40 ELSE nik_dd END) = 29 AND (nik_yy % 4) <> 0)
                 OR RIGHT(ktp_s, 4) = '0000'                                    THEN '10. SUSPECT - 16 DIGIT TAPI STRUKTUR NIK TIDAK VALID (provinsi/kalender/seq 0000)'
            WHEN ktp_trim <> ktp_s                                              THEN '11. PERLU CLEANUP - 16 DIGIT VALID TAPI ADA SPASI/TITIK/STRIP'
            ELSE                                                                     '12. VALID - 16 DIGIT NUMERIC & STRUKTUR NIK WAJAR'
        END AS status_ktp
    FROM ktp_parsed
) x
GROUP BY status_ktp
ORDER BY status_ktp;


-- 3.5B. KTP — Cross-Check NIK Valid 16 Digit vs Kolom BIRTHDATE & SEX
WITH nik_valid AS (
    SELECT
        birthdate,
        sex_clean,
        TRY_CAST(SUBSTRING(ktp_s, 7, 2) AS INT)                                 AS nik_dd_raw,
        TRY_CAST(SUBSTRING(ktp_s, 9, 2) AS INT)                                 AS nik_mm,
        TRY_CAST(SUBSTRING(ktp_s, 11, 2) AS INT)                                AS nik_yy
    FROM (
        SELECT
            birthdate,
            UPPER(LTRIM(RTRIM(sex)))                                                        AS sex_clean,
            REPLACE(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '') AS ktp_s
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE ktp IS NOT NULL
    ) t
    WHERE LEN(ktp_s) = 16
      AND ktp_s NOT LIKE '%[^0-9]%'
      AND REPLACE(ktp_s, LEFT(ktp_s, 1), '') <> ''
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
-- 3.6. NPWP — Validitas NPWP (15 Digit Lama + Cek 00000, WP Badan, KPP 000) (v2: FAST)
-- ----------------------------------------------------------------------------
WITH npwp_parsed AS (
    SELECT
        npwp_trim,
        npwp_s,
        COUNT(*) AS cnt
    FROM (
        SELECT
            LTRIM(RTRIM(TRANSLATE(npwp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))              AS npwp_trim,
            REPLACE(TRANSLATE(npwp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '') AS npwp_s
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
    ) t
    GROUP BY npwp_trim, npwp_s
)
SELECT
    status_npwp,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN npwp_trim IS NULL                                              THEN '01. NULL'
            WHEN npwp_trim = ''                                                 THEN '02. BLANK / SPASI'
            WHEN npwp_s = ''                                                    THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN LEFT(npwp_s, 1) = '0' AND npwp_s NOT LIKE '%[^0]%'             THEN '03. INVALID - HANYA NOL (00000 / 00.000.000.0-000.000)'
            WHEN LEN(npwp_s) >= 2 AND LEFT(npwp_s, 1) = RIGHT(npwp_s, 1)
                 AND REPLACE(npwp_s, LEFT(npwp_s, 1), '') = ''                  THEN '04. INVALID - ANGKA BERULANG (1111.../9999...)'
            WHEN UPPER(npwp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO NPWP', 'TIDAK PUNYA', 'KOSONG', 'XXX', 'DUMMY')
                 OR npwp_s IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN npwp_trim LIKE '%[0-9][Ee][+-][0-9]%'                          THEN '06. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN npwp_s LIKE '%[^0-9]%'                                         THEN '07. INVALID - MENGANDUNG HURUF / SIMBOL LAIN'
            WHEN LEN(npwp_s) = 15
                 AND (LEFT(npwp_s, 2) = '00'
                      OR SUBSTRING(npwp_s, 3, 6) = '000000'
                      OR SUBSTRING(npwp_s, 10, 3) = '000')                      THEN '08. SUSPECT - 15 DIGIT STRUKTUR DUMMY (awal 00 / reg 000000 / KPP 000)'
            WHEN LEN(npwp_s) = 15 AND LEFT(npwp_s, 2) IN ('01', '02', '03')     THEN '09. SUSPECT - 15 DIGIT PREFIX WP BADAN (01/02/03) DI DATA INDIVIDU'
            WHEN LEN(npwp_s) = 15 AND npwp_trim = npwp_s                        THEN '10. VALID - 15 DIGIT (FORMAT LAMA - POLOS)'
            WHEN LEN(npwp_s) = 15 AND npwp_trim <> npwp_s                       THEN '11. VALID - 15 DIGIT (FORMAT LAMA - DENGAN TITIK/STRIP)'
            WHEN LEN(npwp_s) = 16                                               THEN '12. INFO - 16 DIGIT NUMERIC (FORMAT BARU / NIK)'
            ELSE                                                                     '13. INVALID - PANJANG BUKAN 15/16 DIGIT'
        END AS status_npwp
    FROM npwp_parsed
) x
GROUP BY status_npwp
ORDER BY status_npwp;


-- ----------------------------------------------------------------------------
-- 3.7A. SID — Validitas SID KSEI Individu (IDD/IDF + DDMM + 8 digit) (v2: FAST)
-- ----------------------------------------------------------------------------
WITH sid_parsed AS (
    SELECT
        sid_clean,
        sid_dd,
        sid_mm,
        COUNT(*) AS cnt
    FROM (
        SELECT
            sid_clean,
            CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 THEN TRY_CAST(SUBSTRING(sid_clean, 4, 2) AS INT) END AS sid_dd,
            CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 THEN TRY_CAST(SUBSTRING(sid_clean, 6, 2) AS INT) END AS sid_mm
        FROM (
            SELECT UPPER(LTRIM(RTRIM(TRANSLATE(sid, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS sid_clean
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
        ) t1
    ) t2
    GROUP BY sid_clean, sid_dd, sid_mm
)
SELECT
    status_sid,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN sid_clean IS NULL                                              THEN '01. NULL'
            WHEN sid_clean = ''                                                 THEN '02. BLANK / SPASI'
            WHEN LEFT(sid_clean, 1) = '0' AND sid_clean NOT LIKE '%[^0]%'       THEN '03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(sid_clean) >= 2 AND LEFT(sid_clean, 1) = RIGHT(sid_clean, 1)
                 AND REPLACE(sid_clean, LEFT(sid_clean, 1), '') = ''            THEN '04. INVALID - KARAKTER BERULANG (1111.../AAAA...)'
            WHEN sid_clean IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO SID', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                                                                                THEN '05. INVALID - DUMMY / PLACEHOLDER'
            WHEN sid_clean LIKE '%[^A-Z0-9]%'                                   THEN '06. INVALID - MENGANDUNG SPASI / SIMBOL'
            WHEN LEN(sid_clean) <> 15                                           THEN '07. INVALID - PANJANG BUKAN 15 KARAKTER'
            WHEN sid_dd IS NULL                                                 THEN '13. PERLU CEK - 15 KARAKTER ALFANUMERIK (POLA LAIN)'
            WHEN SUBSTRING(sid_clean, 4, 1) = RIGHT(sid_clean, 1)
                 AND REPLACE(SUBSTRING(sid_clean, 4, 12), SUBSTRING(sid_clean, 4, 1), '') = ''
                                                                                THEN '08. INVALID - PREFIX + ANGKA BERULANG/NOL (mis. IDD000000000000)'
            WHEN LEFT(sid_clean, 2) IN ('CP', 'MF', 'IB', 'IF', 'SC', 'IS', 'PF', 'FD', 'OT')
                 AND SUBSTRING(sid_clean, 3, 1) IN ('D', 'F')                   THEN '09. SUSPECT - PREFIX SID NON-INDIVIDU (CP/MF/IB/IF/SC/dll)'
            WHEN LEFT(sid_clean, 3) NOT IN ('IDD', 'IDF')                       THEN '10. INVALID - PREFIX SID TIDAK DIKENAL (BUKAN IDD/IDF)'
            WHEN NOT (sid_dd BETWEEN 1 AND 31)
                 OR NOT (sid_mm BETWEEN 1 AND 12)
                 OR (sid_mm IN (4, 6, 9, 11) AND sid_dd > 30)
                 OR (sid_mm = 2 AND sid_dd > 29)                                THEN '11. SUSPECT - IDD/IDF TAPI DDMM POSISI 4-7 TIDAK VALID'
            ELSE                                                                     '12. VALID - SID KSEI INDIVIDU (IDD/IDF + DDMM + 8 DIGIT)'
        END AS status_sid
    FROM sid_parsed
) x
GROUP BY status_sid
ORDER BY status_sid;


-- 3.7B. SID — Distribusi Top 20 Prefix (3 Karakter Pertama) & Panjang SID
SELECT TOP 20
    LEFT(sid_clean, 3)                                                          AS prefix_3char,
    LEN(sid_clean)                                                              AS panjang_sid,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM (
    SELECT
        cif,
        UPPER(LTRIM(RTRIM(TRANSLATE(sid, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS sid_clean
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE sid IS NOT NULL
) t
WHERE sid_clean <> ''
GROUP BY LEFT(sid_clean, 3), LEN(sid_clean)
ORDER BY jumlah_baris DESC;


-- 3.7C. SID — Cross-Check DDMM pada SID Individu (IDD/IDF posisi 4-7) vs BIRTHDATE
WITH sid_valid AS (
    SELECT
        birthdate,
        TRY_CAST(SUBSTRING(sid_clean, 4, 2) AS INT)                             AS sid_dd,
        TRY_CAST(SUBSTRING(sid_clean, 6, 2) AS INT)                             AS sid_mm
    FROM (
        SELECT
            birthdate,
            UPPER(LTRIM(RTRIM(TRANSLATE(sid, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS sid_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE sid IS NOT NULL
    ) t
    WHERE LEN(sid_clean) = 15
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
-- 3.8A. NAME — Validitas Nama Nasabah Individu (v2: FAST)
-- ----------------------------------------------------------------------------
WITH nm_parsed AS (
    SELECT
        UPPER(LTRIM(RTRIM(TRANSLATE(name, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS nm_clean,
        COUNT(*) AS cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    GROUP BY UPPER(LTRIM(RTRIM(TRANSLATE(name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))
)
SELECT
    status_name,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN nm_clean IS NULL                                               THEN '01. NULL'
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
                 OR (LEN(nm_clean) >= 2 AND LEFT(nm_clean, 1) = RIGHT(nm_clean, 1) AND REPLACE(nm_clean, LEFT(nm_clean, 1), '') = '')
                                                                                THEN '04. INVALID - DUMMY / PLACEHOLDER / KEYBOARD MASH'
            WHEN LEN(nm_clean) <= 2                                             THEN '05. SUSPECT - TERLALU PENDEK (1-2 KARAKTER)'
            WHEN (' ' + nm_clean + ' ') LIKE '% PT %' OR (' ' + nm_clean + ' ') LIKE '% PT.%' OR (' ' + nm_clean + ' ') LIKE '%,PT %' OR (' ' + nm_clean + ' ') LIKE '% PT,%'
                 OR (' ' + nm_clean + ' ') LIKE '% CV %' OR (' ' + nm_clean + ' ') LIKE '% CV.%'
                 OR (' ' + nm_clean + ' ') LIKE '% UD %' OR (' ' + nm_clean + ' ') LIKE '% UD.%'
                 OR (' ' + nm_clean + ' ') LIKE '% PD %' OR (' ' + nm_clean + ' ') LIKE '% PD.%'
                 OR (' ' + nm_clean + ' ') LIKE '% TBK %' OR (' ' + nm_clean + ' ') LIKE '% TBK.%'
                 OR (' ' + nm_clean + ' ') LIKE '% FIRMA %' OR (' ' + nm_clean + ' ') LIKE '% PERUM %' OR (' ' + nm_clean + ' ') LIKE '% PERUSDA %'
                 OR (' ' + nm_clean + ' ') LIKE '% YAYASAN %' OR (' ' + nm_clean + ' ') LIKE '% KOPERASI %'
                 OR (' ' + nm_clean + ' ') LIKE '% PERSERO %' OR (' ' + nm_clean + ' ') LIKE '% BANK %'
                 OR (' ' + nm_clean + ' ') LIKE '% PEMKAB %' OR (' ' + nm_clean + ' ') LIKE '% PEMKOT %' OR (' ' + nm_clean + ' ') LIKE '% PEMPROV %'
                 OR (' ' + nm_clean + ' ') LIKE '% DINAS %' OR (' ' + nm_clean + ' ') LIKE '% RUMAH SAKIT %' OR (' ' + nm_clean + ' ') LIKE '% UNIVERSITAS %'
                 OR (' ' + nm_clean + ' ') LIKE '% DANA PENSIUN %' OR (' ' + nm_clean + ' ') LIKE '% REKSA DANA %'
                 OR (' ' + nm_clean + ' ') LIKE '% LTD %' OR (' ' + nm_clean + ' ') LIKE '% PTE %' OR (' ' + nm_clean + ' ') LIKE '% CORP %'
                 OR (' ' + nm_clean + ' ') LIKE '% LLC %' OR (' ' + nm_clean + ' ') LIKE '% INC %' OR (' ' + nm_clean + ' ') LIKE '% GMBH %'
                                                                                THEN '06. SUSPECT - TERINDIKASI KORPORASI / INSTANSI'
            WHEN nm_clean LIKE '%[0-9]%'                                        THEN '07. SUSPECT - MENGANDUNG ANGKA'
            WHEN nm_clean LIKE '%[^A-Z0-9 .,''()/-]%'                           THEN '08. SUSPECT - MENGANDUNG SIMBOL ANEH (@/_/$/#/dll)'
            ELSE                                                                     '09. VALID - NAMA INDIVIDU WAJAR'
        END AS status_name
    FROM nm_parsed
) x
GROUP BY status_name
ORDER BY status_name;


-- ----------------------------------------------------------------------------
-- 3.8B. MOTHER_NAME — Validitas Nama Ibu Kandung (v2: FAST)
-- ----------------------------------------------------------------------------
WITH mn_parsed AS (
    SELECT
        mn_clean,
        CASE WHEN nm_clean IS NOT NULL AND nm_clean <> '' AND mn_clean = nm_clean THEN 1 ELSE 0 END AS is_same_as_name,
        COUNT(*) AS cnt
    FROM (
        SELECT
            UPPER(LTRIM(RTRIM(TRANSLATE(name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))        AS nm_clean,
            UPPER(LTRIM(RTRIM(TRANSLATE(mother_name, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS mn_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
    ) t
    GROUP BY
        mn_clean,
        CASE WHEN nm_clean IS NOT NULL AND nm_clean <> '' AND mn_clean = nm_clean THEN 1 ELSE 0 END
)
SELECT
    status_mother_name,
    SUM(cnt)                                                                    AS jumlah_baris,
    CAST(100.0 * SUM(cnt) / NULLIF(SUM(SUM(cnt)) OVER (), 0) AS DECIMAL(6, 2))  AS pct_total
FROM (
    SELECT
        cnt,
        CASE
            WHEN mn_clean IS NULL                                               THEN '01. NULL'
            WHEN mn_clean = ''                                                  THEN '02. BLANK / SPASI'
            WHEN mn_clean NOT LIKE '%[A-Z]%'                                    THEN '03. INVALID - TANPA HURUF (HANYA ANGKA/NOL/SIMBOL)'
            WHEN mn_clean IN (
                     'NA', 'N/A', 'NONE', 'NULL', 'UNKNOWN', 'TIDAK ADA', 'TIDAK DIKETAHUI',
                     'BELUM ADA', 'KOSONG', 'TEST', 'DUMMY', 'XXX', 'XXXX',
                     'IBU', 'MAMA', 'MAMAH', 'BUNDA', 'ORANG TUA', 'ALM', 'ALMARHUMAH',
                     'NY', 'NYONYA', 'MRS', 'MOTHER', 'MOM',
                     'ASDF', 'ASDFG', 'ASDFGHJKL', 'QWERTY', 'QWER', 'ZXCV', 'ABCD'
                 )
                 OR (LEN(mn_clean) >= 2 AND LEFT(mn_clean, 1) = RIGHT(mn_clean, 1) AND REPLACE(mn_clean, LEFT(mn_clean, 1), '') = '')
                                                                                THEN '04. INVALID - DUMMY / PLACEHOLDER (IBU/NA/XXX/dll)'
            WHEN LEN(mn_clean) <= 2                                             THEN '05. SUSPECT - TERLALU PENDEK (1-2 KARAKTER)'
            WHEN mn_clean LIKE '%[0-9]%'                                        THEN '06. SUSPECT - MENGANDUNG ANGKA'
            WHEN mn_clean LIKE '%[^A-Z0-9 .,''()/-]%'                           THEN '07. SUSPECT - MENGANDUNG SIMBOL ANEH (@/_/$/#/dll)'
            WHEN is_same_as_name = 1                                            THEN '08. SUSPECT - SAMA PERSIS DENGAN NAMA NASABAH'
            ELSE                                                                     '09. VALID - NAMA IBU WAJAR'
        END AS status_mother_name
    FROM mn_parsed
) x
GROUP BY status_mother_name
ORDER BY status_mother_name;


-- 3.8C. [PII - SKIP JIKA KETAT] MOTHER_NAME — Top 20 Nilai Paling Sering Muncul
SELECT TOP 20
    UPPER(LTRIM(RTRIM(mother_name)))                                            AS mother_name_clean,
    COUNT(*)                                                                    AS jumlah_baris,
    COUNT(DISTINCT cif)                                                         AS jumlah_cif
FROM dbo.NAMA_TABEL WITH (NOLOCK)
WHERE mother_name IS NOT NULL AND LTRIM(RTRIM(mother_name)) <> ''
GROUP BY UPPER(LTRIM(RTRIM(mother_name)))
ORDER BY jumlah_cif DESC, jumlah_baris DESC;


/* ============================================================================
   BAGIAN 4: POTENSI DUPLIKAT ANTAR-CIF (KESIAPAN DEDUP - 100% AGREGAT)
   ============================================================================ */

-- 4A. Shared KTP (16 digit valid) antar CIF berbeda
SELECT
    'KTP (16 digit valid)'                                                      AS identifier,
    COUNT(*)                                                                    AS jumlah_nilai_dipakai_lebih_dari_1_cif,
    COALESCE(SUM(cif_cnt), 0)                                                   AS total_cif_terlibat,
    COALESCE(MAX(cif_cnt), 0)                                                   AS max_cif_per_nilai
FROM (
    SELECT ktp_clean, COUNT(DISTINCT cif_clean) AS cif_cnt
    FROM (
        SELECT
            LTRIM(RTRIM(cif)) AS cif_clean,
            REPLACE(TRANSLATE(ktp, ' -.', '   '), ' ', '') AS ktp_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL AND ktp IS NOT NULL
    ) a
    WHERE cif_clean <> ''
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
    FROM (
        SELECT
            LTRIM(RTRIM(cif)) AS cif_clean,
            UPPER(LTRIM(RTRIM(sid))) AS sid_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL AND sid IS NOT NULL
    ) a
    WHERE cif_clean <> ''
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
    FROM (
        SELECT
            LTRIM(RTRIM(cif)) AS cif_clean,
            REPLACE(TRANSLATE(npwp, ' -.', '   '), ' ', '') AS npwp_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL AND npwp IS NOT NULL
    ) a
    WHERE cif_clean <> ''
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
    FROM (
        SELECT
            cif_clean,
            CASE
                WHEN hp_s LIKE '+628%' THEN '0' + SUBSTRING(hp_s, 4, 50)
                WHEN hp_s LIKE '628%'  THEN '0' + SUBSTRING(hp_s, 3, 50)
                WHEN hp_s LIKE '08%'   THEN hp_s
                ELSE ''
            END AS hp_norm
        FROM (
            SELECT
                LTRIM(RTRIM(cif)) AS cif_clean,
                REPLACE(TRANSLATE(hp, ' -().', '     '), ' ', '') AS hp_s
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
            WHERE cif IS NOT NULL AND hp IS NOT NULL
        ) a
    ) b
    WHERE cif_clean <> ''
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
    FROM (
        SELECT
            LTRIM(RTRIM(cif)) AS cif_clean,
            LOWER(LTRIM(RTRIM(email))) AS em_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL AND email IS NOT NULL
    ) a
    WHERE cif_clean <> ''
      AND em_clean LIKE '%_@%_.__%'
      AND em_clean NOT LIKE '% %'
      AND CHARINDEX('@', em_clean, CHARINDEX('@', em_clean) + 1) = 0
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
    FROM (
        SELECT
            LTRIM(RTRIM(cif)) AS cif_clean,
            UPPER(LTRIM(RTRIM(name))) AS nm_clean,
            birthdate
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL AND name IS NOT NULL AND birthdate IS NOT NULL
    ) a
    WHERE cif_clean <> ''
      AND LEN(nm_clean) > 2
      AND birthdate > '1901-01-01' AND birthdate <= CAST(GETDATE() AS DATE)
    GROUP BY nm_clean, birthdate
    HAVING COUNT(DISTINCT cif_clean) > 1
) t;


/* ============================================================================
   BAGIAN 5: [PII - SKIP JIKA KETAT] SAMPEL NILAI BERMASALAH (TOP 30)
   ============================================================================ */

-- 5A. Sampel HP Bermasalah
WITH hp_parsed AS (
    SELECT
        hp,
        hp_s,
        hp_norm,
        COUNT(*) AS cnt
    FROM (
        SELECT
            hp,
            hp_s,
            CASE
                WHEN hp_s LIKE '+628%' THEN '0' + SUBSTRING(hp_s, 4, 50)
                WHEN hp_s LIKE '628%'  THEN '0' + SUBSTRING(hp_s, 3, 50)
                WHEN hp_s LIKE '08%'   THEN hp_s
                ELSE ''
            END AS hp_norm
        FROM (
            SELECT
                hp,
                REPLACE(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13) + '-().', '       '), ' ', '') AS hp_s
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
            WHERE hp IS NOT NULL AND LTRIM(RTRIM(hp)) <> ''
        ) t1
    ) t2
    GROUP BY hp, hp_s, hp_norm
)
SELECT TOP 30
    hp                                                                          AS sample_hp_invalid,
    cnt                                                                         AS jumlah_baris
FROM hp_parsed
WHERE NOT (
      hp_norm <> ''
      AND hp_norm NOT LIKE '%[^0-9]%'
      AND CHARINDEX('+', hp_s, 2) = 0
      AND LEN(hp_norm) BETWEEN 10 AND 14
      AND LEFT(hp_norm, 3) IN ('081', '082', '083', '085', '087', '088', '089')
      AND SUBSTRING(hp_norm, 4, 1) <> '0'
      AND REPLACE(SUBSTRING(hp_norm, 5, 50), SUBSTRING(hp_norm, 5, 1), '') <> ''
      AND REPLACE(SUBSTRING(hp_norm, 3, 50), SUBSTRING(hp_norm, 3, 2), '') <> ''
      AND hp_norm NOT IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
  )
ORDER BY cnt DESC;


-- 5B. Sampel EMAIL Bermasalah
WITH em_dist AS (
    SELECT LOWER(LTRIM(RTRIM(email))) AS e, COUNT(*) AS cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE email IS NOT NULL AND LTRIM(RTRIM(email)) <> ''
    GROUP BY LOWER(LTRIM(RTRIM(email)))
)
SELECT TOP 30
    e                                                                           AS sample_email_invalid,
    cnt                                                                         AS jumlah_baris
FROM em_dist
WHERE CHARINDEX('@', e) = 0
   OR CHARINDEX('@', e, CHARINDEX('@', e) + 1) > 0
   OR e LIKE '% %'
   OR e LIKE '%[,;]%'
   OR e LIKE '%[^a-z0-9._%+@-]%'
   OR e NOT LIKE '%_@%_.__%'
   OR e LIKE '%..%'
   OR e LIKE '%.-%'
   OR e LIKE '%-.%'
ORDER BY cnt DESC;


-- 5C. Sampel NPWP Bermasalah / All-Zero / WP Badan
WITH npwp_dist AS (
    SELECT
        npwp,
        REPLACE(TRANSLATE(npwp, ' -.', '   '), ' ', '') AS n_s,
        COUNT(*) AS cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE npwp IS NOT NULL AND LTRIM(RTRIM(npwp)) <> ''
    GROUP BY npwp, REPLACE(TRANSLATE(npwp, ' -.', '   '), ' ', '')
)
SELECT TOP 30
    npwp                                                                        AS sample_npwp_invalid,
    cnt                                                                         AS jumlah_baris
FROM npwp_dist
WHERE n_s = ''
   OR n_s NOT LIKE '%[^0]%'
   OR n_s LIKE '%[^0-9]%'
   OR LEN(n_s) NOT IN (15, 16)
   OR LEFT(n_s, 2) IN ('00', '01', '02', '03')
   OR SUBSTRING(n_s, 3, 6) = '000000'
   OR (LEN(n_s) = 15 AND SUBSTRING(n_s, 10, 3) = '000')
   OR (LEN(n_s) >= 2 AND LEFT(n_s, 1) = RIGHT(n_s, 1) AND REPLACE(n_s, LEFT(n_s, 1), '') = '')
   OR n_s IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
ORDER BY cnt DESC;


-- 5D. Sampel KTP Bermasalah
WITH ktp_dist AS (
    SELECT
        ktp,
        REPLACE(TRANSLATE(ktp, ' -.', '   '), ' ', '') AS k_s,
        COUNT(*) AS cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE ktp IS NOT NULL AND LTRIM(RTRIM(ktp)) <> ''
    GROUP BY ktp, REPLACE(TRANSLATE(ktp, ' -.', '   '), ' ', '')
)
SELECT TOP 30
    ktp                                                                         AS sample_ktp_invalid,
    cnt                                                                         AS jumlah_baris
FROM ktp_dist
WHERE k_s = ''
   OR LEN(k_s) <> 16
   OR k_s LIKE '%[^0-9]%'
   OR k_s NOT LIKE '%[^0]%'
   OR (LEN(k_s) >= 2 AND LEFT(k_s, 1) = RIGHT(k_s, 1) AND REPLACE(k_s, LEFT(k_s, 1), '') = '')
   OR RIGHT(k_s, 4) = '0000'
   OR LEFT(k_s, 2) NOT IN (
          '11','12','13','14','15','16','17','18','19','21',
          '31','32','33','34','35','36','51','52','53',
          '61','62','63','64','65','71','72','73','74','75','76',
          '81','82','91','92','93','94','95','96'
      )
ORDER BY cnt DESC;


-- 5E. Sampel SID Bermasalah / Non-Individu
WITH sid_dist AS (
    SELECT UPPER(LTRIM(RTRIM(sid))) AS s_c, COUNT(*) AS cnt
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE sid IS NOT NULL AND LTRIM(RTRIM(sid)) <> ''
    GROUP BY UPPER(LTRIM(RTRIM(sid)))
)
SELECT TOP 30
    s_c                                                                         AS sample_sid_invalid,
    cnt                                                                         AS jumlah_baris
FROM sid_dist
WHERE NOT (
      LEN(s_c) = 15
      AND LEFT(s_c, 3) IN ('IDD', 'IDF')
      AND s_c LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
      AND REPLACE(SUBSTRING(s_c, 4, 12), SUBSTRING(s_c, 4, 1), '') <> ''
      AND TRY_CAST(SUBSTRING(s_c, 4, 2) AS INT) BETWEEN 1 AND 31
      AND TRY_CAST(SUBSTRING(s_c, 6, 2) AS INT) BETWEEN 1 AND 12
  )
ORDER BY cnt DESC;
