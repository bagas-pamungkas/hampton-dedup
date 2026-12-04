/* ============================================================================
   VALIDASI NOMOR HP NASABAH DARI #base_hsbc — TETAP 1 ROW x 3 KOLOM SEJAJAR (FAST)
   ============================================================================
   - Sumber     : #base_hsbc (cif, ZBTENO, ZBTEN2, ZBTEN3; ~3.7 juta baris)
   - Strategi   : Tetap 1 baris = 3 kolom sejajar (TANPA UNION, TANPA JOIN, TANPA UPDATE,
                  TANPA nested subquery, TANPA PATINDEX berat).
                  Jika 1 sel berisi >1 nomor dipisah , ; / | (misal "03177182688/+62818332688"
                  atau "S:0811367425, P: 0813487297"), bagian ke-2 ikut diekstrak khusus baris tsb.
   - Tabel      : #hp_raw (sementara, langsung di-drop) -> #stage_hp -> #cif_hp(cif, hp_flag)
   - Skema Flag :
       * 0 = NULL / KOSONG (ketiga kolom kosong/NULL di semua baris CIF)
       * 1 = INVALID (telepon kantor/rumah/fax seperti 021xxx / 031xxx / +65 6xxx / +852 2xxx,
                      kode area saja seperti 021, dummy/urut seperti 0812345678 / 081200000000, E+)
       * 2 = VALID (setidaknya punya 1 nomor HP Indo / luar negeri yang valid, termasuk nomor cantik
                    seperti 0895378888888 atau 08155555558 selama bukan seluruh subscriber berulang)
   ============================================================================ */

SET NOCOUNT ON;

DROP TABLE IF EXISTS #hp_raw;
DROP TABLE IF EXISTS #stage_hp;
DROP TABLE IF EXISTS #cif_hp;


-- ============================================================================
-- STEP 1A: Bersihkan karakter non-angka pada 3 kolom sejajar (bagian ke-1 jika ada , ; / |)
--          Fast-path mayoritas baris (tanpa huruf & tanpa ,;|/) hanya pakai TRANSLATE 9 karakter.
-- ============================================================================
SELECT
    cif,

    -- Kolom 1: ZBTENO (ambil bagian pertama jika ada pemisah , ; / | di posisi >= 8)
    CASE WHEN ZBTENO IS NULL OR LTRIM(RTRIM(TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13), '   '))) = '' THEN 1 ELSE 0 END AS empty1,
    CASE
        WHEN ZBTENO IS NULL THEN 0
        WHEN (CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
                   THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                   ELSE CAST(ZBTENO AS VARCHAR(100)) END) LIKE '%+%'
             OR LTRIM(CAST(ZBTENO AS VARCHAR(100))) LIKE '00[1-9]%'
             OR LTRIM(CAST(ZBTENO AS VARCHAR(100))) LIKE '(00[1-9]%'
        THEN 1 ELSE 0
    END AS intl1,
    CASE
        WHEN ZBTENO IS NULL THEN 0
        WHEN (CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
                   THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                   ELSE CAST(ZBTENO AS VARCHAR(100)) END) LIKE '%[0-9][Ee][+-][0-9]%'
             OR UPPER(CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
                           THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                           ELSE CAST(ZBTENO AS VARCHAR(100)) END) LIKE '%FAX%'
             OR UPPER(CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
                           THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                           ELSE CAST(ZBTENO AS VARCHAR(100)) END) LIKE '%FAKS%'
        THEN 1 ELSE 0
    END AS bad1,
    CAST(CASE
        WHEN ZBTENO IS NULL THEN ''
        WHEN CAST(ZBTENO AS VARCHAR(100)) NOT LIKE '%[A-Za-z,;|/]%'
            THEN REPLACE(TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13) + '+-(). ', '         '), ' ', '')
        ELSE REPLACE(TRANSLATE(
            CASE
                WHEN CHARINDEX('EXT', UPPER(
                    CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
                         THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                         ELSE CAST(ZBTENO AS VARCHAR(100)) END
                ), 6) > 0
                THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('EXT', UPPER(CAST(ZBTENO AS VARCHAR(100))), 6) - 1)
                WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
                THEN LEFT(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                ELSE CAST(ZBTENO AS VARCHAR(100))
            END,
            CHAR(9) + CHAR(10) + CHAR(13) + ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
            SPACE(88)
        ), ' ', '')
    END AS VARCHAR(60)) AS d1,

    -- Kolom 2: ZBTEN2
    CASE WHEN ZBTEN2 IS NULL OR LTRIM(RTRIM(TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13), '   '))) = '' THEN 1 ELSE 0 END AS empty2,
    CASE
        WHEN ZBTEN2 IS NULL THEN 0
        WHEN (CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                   THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                   ELSE CAST(ZBTEN2 AS VARCHAR(100)) END) LIKE '%+%'
             OR LTRIM(CAST(ZBTEN2 AS VARCHAR(100))) LIKE '00[1-9]%'
             OR LTRIM(CAST(ZBTEN2 AS VARCHAR(100))) LIKE '(00[1-9]%'
        THEN 1 ELSE 0
    END AS intl2,
    CASE
        WHEN ZBTEN2 IS NULL THEN 0
        WHEN (CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                   THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                   ELSE CAST(ZBTEN2 AS VARCHAR(100)) END) LIKE '%[0-9][Ee][+-][0-9]%'
             OR UPPER(CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                           THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                           ELSE CAST(ZBTEN2 AS VARCHAR(100)) END) LIKE '%FAX%'
             OR UPPER(CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                           THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                           ELSE CAST(ZBTEN2 AS VARCHAR(100)) END) LIKE '%FAKS%'
        THEN 1 ELSE 0
    END AS bad2,
    CAST(CASE
        WHEN ZBTEN2 IS NULL THEN ''
        WHEN CAST(ZBTEN2 AS VARCHAR(100)) NOT LIKE '%[A-Za-z,;|/]%'
            THEN REPLACE(TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13) + '+-(). ', '         '), ' ', '')
        ELSE REPLACE(TRANSLATE(
            CASE
                WHEN CHARINDEX('EXT', UPPER(
                    CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                         THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                         ELSE CAST(ZBTEN2 AS VARCHAR(100)) END
                ), 6) > 0
                THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('EXT', UPPER(CAST(ZBTEN2 AS VARCHAR(100))), 6) - 1)
                WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                THEN LEFT(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                ELSE CAST(ZBTEN2 AS VARCHAR(100))
            END,
            CHAR(9) + CHAR(10) + CHAR(13) + ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
            SPACE(88)
        ), ' ', '')
    END AS VARCHAR(60)) AS d2,

    -- Kolom 3: ZBTEN3
    CASE WHEN ZBTEN3 IS NULL OR LTRIM(RTRIM(TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13), '   '))) = '' THEN 1 ELSE 0 END AS empty3,
    CASE
        WHEN ZBTEN3 IS NULL THEN 0
        WHEN (CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                   THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                   ELSE CAST(ZBTEN3 AS VARCHAR(100)) END) LIKE '%+%'
             OR LTRIM(CAST(ZBTEN3 AS VARCHAR(100))) LIKE '00[1-9]%'
             OR LTRIM(CAST(ZBTEN3 AS VARCHAR(100))) LIKE '(00[1-9]%'
        THEN 1 ELSE 0
    END AS intl3,
    CASE
        WHEN ZBTEN3 IS NULL THEN 0
        WHEN (CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                   THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                   ELSE CAST(ZBTEN3 AS VARCHAR(100)) END) LIKE '%[0-9][Ee][+-][0-9]%'
             OR UPPER(CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                           THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                           ELSE CAST(ZBTEN3 AS VARCHAR(100)) END) LIKE '%FAX%'
             OR UPPER(CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                           THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                           ELSE CAST(ZBTEN3 AS VARCHAR(100)) END) LIKE '%FAKS%'
        THEN 1 ELSE 0
    END AS bad3,
    CAST(CASE
        WHEN ZBTEN3 IS NULL THEN ''
        WHEN CAST(ZBTEN3 AS VARCHAR(100)) NOT LIKE '%[A-Za-z,;|/]%'
            THEN REPLACE(TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13) + '+-(). ', '         '), ' ', '')
        ELSE REPLACE(TRANSLATE(
            CASE
                WHEN CHARINDEX('EXT', UPPER(
                    CASE WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                         THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                         ELSE CAST(ZBTEN3 AS VARCHAR(100)) END
                ), 6) > 0
                THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('EXT', UPPER(CAST(ZBTEN3 AS VARCHAR(100))), 6) - 1)
                WHEN CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
                THEN LEFT(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) - 1)
                ELSE CAST(ZBTEN3 AS VARCHAR(100))
            END,
            CHAR(9) + CHAR(10) + CHAR(13) + ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
            SPACE(88)
        ), ' ', '')
    END AS VARCHAR(60)) AS d3
INTO #hp_raw
FROM #base_hsbc
WHERE cif IS NOT NULL;


-- ============================================================================
-- STEP 1B: Khusus baris kecil yg punya nomor ke-2 setelah , ; / | (misal "03177182688/+62818332688")
--          Ambil bagian ke-2 agar jika bagian ke-1 telepon kantor (031/021), bagian ke-2 tetap tercek!
-- ============================================================================
INSERT INTO #hp_raw (cif, empty1, intl1, bad1, d1, empty2, intl2, bad2, d2, empty3, intl3, bad3, d3)
SELECT
    cif,
    CASE WHEN s1 = '' THEN 1 ELSE 0 END,
    CASE WHEN s1 LIKE '%+%' OR LTRIM(s1) LIKE '00[1-9]%' OR LTRIM(s1) LIKE '(00[1-9]%' THEN 1 ELSE 0 END,
    CASE WHEN s1 LIKE '%[0-9][Ee][+-][0-9]%' OR UPPER(s1) LIKE '%FAX%' OR UPPER(s1) LIKE '%FAKS%' THEN 1 ELSE 0 END,
    CAST(REPLACE(TRANSLATE(
        CASE WHEN CHARINDEX('/', TRANSLATE(s1, ',;|', '///'), 8) > 0 THEN LEFT(s1, CHARINDEX('/', TRANSLATE(s1, ',;|', '///'), 8) - 1) ELSE s1 END,
        CHAR(9) + CHAR(10) + CHAR(13) + ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(88)
    ), ' ', '') AS VARCHAR(60)),

    CASE WHEN s2 = '' THEN 1 ELSE 0 END,
    CASE WHEN s2 LIKE '%+%' OR LTRIM(s2) LIKE '00[1-9]%' OR LTRIM(s2) LIKE '(00[1-9]%' THEN 1 ELSE 0 END,
    CASE WHEN s2 LIKE '%[0-9][Ee][+-][0-9]%' OR UPPER(s2) LIKE '%FAX%' OR UPPER(s2) LIKE '%FAKS%' THEN 1 ELSE 0 END,
    CAST(REPLACE(TRANSLATE(
        CASE WHEN CHARINDEX('/', TRANSLATE(s2, ',;|', '///'), 8) > 0 THEN LEFT(s2, CHARINDEX('/', TRANSLATE(s2, ',;|', '///'), 8) - 1) ELSE s2 END,
        CHAR(9) + CHAR(10) + CHAR(13) + ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(88)
    ), ' ', '') AS VARCHAR(60)),

    CASE WHEN s3 = '' THEN 1 ELSE 0 END,
    CASE WHEN s3 LIKE '%+%' OR LTRIM(s3) LIKE '00[1-9]%' OR LTRIM(s3) LIKE '(00[1-9]%' THEN 1 ELSE 0 END,
    CASE WHEN s3 LIKE '%[0-9][Ee][+-][0-9]%' OR UPPER(s3) LIKE '%FAX%' OR UPPER(s3) LIKE '%FAKS%' THEN 1 ELSE 0 END,
    CAST(REPLACE(TRANSLATE(
        CASE WHEN CHARINDEX('/', TRANSLATE(s3, ',;|', '///'), 8) > 0 THEN LEFT(s3, CHARINDEX('/', TRANSLATE(s3, ',;|', '///'), 8) - 1) ELSE s3 END,
        CHAR(9) + CHAR(10) + CHAR(13) + ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(88)
    ), ' ', '') AS VARCHAR(60))
FROM (
    SELECT
        cif,
        CASE WHEN ZBTENO IS NOT NULL AND CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) > 0
             THEN LTRIM(RTRIM(SUBSTRING(CAST(ZBTENO AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTENO AS VARCHAR(100)), ',;|', '///'), 8) + 1, 100)))
             ELSE '' END AS s1,
        CASE WHEN ZBTEN2 IS NOT NULL AND CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) > 0
             THEN LTRIM(RTRIM(SUBSTRING(CAST(ZBTEN2 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN2 AS VARCHAR(100)), ',;|', '///'), 8) + 1, 100)))
             ELSE '' END AS s2,
        CASE WHEN ZBTEN3 IS NOT NULL AND CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) > 0
             THEN LTRIM(RTRIM(SUBSTRING(CAST(ZBTEN3 AS VARCHAR(100)), CHARINDEX('/', TRANSLATE(CAST(ZBTEN3 AS VARCHAR(100)), ',;|', '///'), 8) + 1, 100)))
             ELSE '' END AS s3
    FROM #base_hsbc
    WHERE cif IS NOT NULL
      AND (
          (ZBTENO IS NOT NULL AND CAST(ZBTENO AS VARCHAR(100)) LIKE '%[,;|/]%')
          OR (ZBTEN2 IS NOT NULL AND CAST(ZBTEN2 AS VARCHAR(100)) LIKE '%[,;|/]%')
          OR (ZBTEN3 IS NOT NULL AND CAST(ZBTEN3 AS VARCHAR(100)) LIKE '%[,;|/]%')
      )
) sp
WHERE s1 <> '' OR s2 <> '' OR s3 <> '';


-- ============================================================================
-- STEP 2: Normalisasi prefix 3 kolom sejajar (00628.., 62628.., 0628.., IDD) -> #stage_hp
-- ============================================================================
SELECT
    cif,
    empty1, intl1, bad1,
    CAST(CASE
        WHEN d1 = ''                                            THEN ''
        WHEN d1 LIKE '000620[1-9]%'                             THEN '0' + SUBSTRING(d1, 7, 50)
        WHEN d1 LIKE '00062[1-9]%'                              THEN '0' + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '0062620[1-9]%'                            THEN '0' + SUBSTRING(d1, 8, 50)
        WHEN d1 LIKE '006262[1-9]%'                             THEN '0' + SUBSTRING(d1, 7, 50)
        WHEN d1 LIKE '00620[1-9]%'                              THEN '0' + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '0062[1-9]%'                               THEN '0' + SUBSTRING(d1, 5, 50)
        WHEN d1 LIKE '06262[1-9]%'                              THEN '0' + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '62620[1-9]%'                              THEN '0' + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '6262[1-9]%'                               THEN '0' + SUBSTRING(d1, 5, 50)
        WHEN d1 LIKE '0620[1-9]%'                               THEN '0' + SUBSTRING(d1, 5, 50)
        WHEN d1 LIKE '062[1-9]%'                                THEN '0' + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '620[1-9]%' AND LEN(d1) >= 9               THEN '0' + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '62[1-9]%'  AND LEN(d1) >= 9               THEN '0' + SUBSTRING(d1, 3, 50)
        WHEN intl1 = 0 AND d1 LIKE '008[1-9]%'
             AND d1 NOT LIKE '0081[03789]%' AND d1 NOT LIKE '0082[012]%'
             AND d1 NOT LIKE '0085[23]%'    AND d1 NOT LIKE '0086%' AND d1 NOT LIKE '00886%'
             AND LEN(d1) BETWEEN 11 AND 15                      THEN '0' + SUBSTRING(d1, 3, 50)
        WHEN intl1 = 0 AND d1 LIKE '8[1-9]%' AND LEN(d1) BETWEEN 9 AND 12 THEN '0' + d1
        WHEN d1 LIKE '006001[0-9]%'                             THEN '60'  + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '6001[0-9]%'                               THEN '60'  + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '006104[0-9]%'                             THEN '61'  + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '6104[0-9]%'                               THEN '61'  + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '004407[0-9]%'                             THEN '44'  + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '4407[0-9]%'                               THEN '44'  + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '00810[789]0%'                             THEN '81'  + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '810[789]0%'                               THEN '81'  + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '0088609[0-9]%'                            THEN '886' + SUBSTRING(d1, 7, 50)
        WHEN d1 LIKE '88609[0-9]%'                              THEN '886' + SUBSTRING(d1, 5, 50)
        WHEN d1 LIKE '008201[0-9]%'                             THEN '82'  + SUBSTRING(d1, 6, 50)
        WHEN d1 LIKE '8201[0-9]%'                               THEN '82'  + SUBSTRING(d1, 4, 50)
        WHEN d1 LIKE '00[1-9]%'                                 THEN SUBSTRING(d1, 3, 50)
        ELSE d1
    END AS VARCHAR(60)) AS hp1,

    empty2, intl2, bad2,
    CAST(CASE
        WHEN d2 = ''                                            THEN ''
        WHEN d2 LIKE '000620[1-9]%'                             THEN '0' + SUBSTRING(d2, 7, 50)
        WHEN d2 LIKE '00062[1-9]%'                              THEN '0' + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '0062620[1-9]%'                            THEN '0' + SUBSTRING(d2, 8, 50)
        WHEN d2 LIKE '006262[1-9]%'                             THEN '0' + SUBSTRING(d2, 7, 50)
        WHEN d2 LIKE '00620[1-9]%'                              THEN '0' + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '0062[1-9]%'                               THEN '0' + SUBSTRING(d2, 5, 50)
        WHEN d2 LIKE '06262[1-9]%'                              THEN '0' + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '62620[1-9]%'                              THEN '0' + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '6262[1-9]%'                               THEN '0' + SUBSTRING(d2, 5, 50)
        WHEN d2 LIKE '0620[1-9]%'                               THEN '0' + SUBSTRING(d2, 5, 50)
        WHEN d2 LIKE '062[1-9]%'                                THEN '0' + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '620[1-9]%' AND LEN(d2) >= 9               THEN '0' + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '62[1-9]%'  AND LEN(d2) >= 9               THEN '0' + SUBSTRING(d2, 3, 50)
        WHEN intl2 = 0 AND d2 LIKE '008[1-9]%'
             AND d2 NOT LIKE '0081[03789]%' AND d2 NOT LIKE '0082[012]%'
             AND d2 NOT LIKE '0085[23]%'    AND d2 NOT LIKE '0086%' AND d2 NOT LIKE '00886%'
             AND LEN(d2) BETWEEN 11 AND 15                      THEN '0' + SUBSTRING(d2, 3, 50)
        WHEN intl2 = 0 AND d2 LIKE '8[1-9]%' AND LEN(d2) BETWEEN 9 AND 12 THEN '0' + d2
        WHEN d2 LIKE '006001[0-9]%'                             THEN '60'  + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '6001[0-9]%'                               THEN '60'  + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '006104[0-9]%'                             THEN '61'  + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '6104[0-9]%'                               THEN '61'  + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '004407[0-9]%'                             THEN '44'  + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '4407[0-9]%'                               THEN '44'  + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '00810[789]0%'                             THEN '81'  + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '810[789]0%'                               THEN '81'  + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '0088609[0-9]%'                            THEN '886' + SUBSTRING(d2, 7, 50)
        WHEN d2 LIKE '88609[0-9]%'                              THEN '886' + SUBSTRING(d2, 5, 50)
        WHEN d2 LIKE '008201[0-9]%'                             THEN '82'  + SUBSTRING(d2, 6, 50)
        WHEN d2 LIKE '8201[0-9]%'                               THEN '82'  + SUBSTRING(d2, 4, 50)
        WHEN d2 LIKE '00[1-9]%'                                 THEN SUBSTRING(d2, 3, 50)
        ELSE d2
    END AS VARCHAR(60)) AS hp2,

    empty3, intl3, bad3,
    CAST(CASE
        WHEN d3 = ''                                            THEN ''
        WHEN d3 LIKE '000620[1-9]%'                             THEN '0' + SUBSTRING(d3, 7, 50)
        WHEN d3 LIKE '00062[1-9]%'                              THEN '0' + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '0062620[1-9]%'                            THEN '0' + SUBSTRING(d3, 8, 50)
        WHEN d3 LIKE '006262[1-9]%'                             THEN '0' + SUBSTRING(d3, 7, 50)
        WHEN d3 LIKE '00620[1-9]%'                              THEN '0' + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '0062[1-9]%'                               THEN '0' + SUBSTRING(d3, 5, 50)
        WHEN d3 LIKE '06262[1-9]%'                              THEN '0' + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '62620[1-9]%'                              THEN '0' + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '6262[1-9]%'                               THEN '0' + SUBSTRING(d3, 5, 50)
        WHEN d3 LIKE '0620[1-9]%'                               THEN '0' + SUBSTRING(d3, 5, 50)
        WHEN d3 LIKE '062[1-9]%'                                THEN '0' + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '620[1-9]%' AND LEN(d3) >= 9               THEN '0' + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '62[1-9]%'  AND LEN(d3) >= 9               THEN '0' + SUBSTRING(d3, 3, 50)
        WHEN intl3 = 0 AND d3 LIKE '008[1-9]%'
             AND d3 NOT LIKE '0081[03789]%' AND d3 NOT LIKE '0082[012]%'
             AND d3 NOT LIKE '0085[23]%'    AND d3 NOT LIKE '0086%' AND d3 NOT LIKE '00886%'
             AND LEN(d3) BETWEEN 11 AND 15                      THEN '0' + SUBSTRING(d3, 3, 50)
        WHEN intl3 = 0 AND d3 LIKE '8[1-9]%' AND LEN(d3) BETWEEN 9 AND 12 THEN '0' + d3
        WHEN d3 LIKE '006001[0-9]%'                             THEN '60'  + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '6001[0-9]%'                               THEN '60'  + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '006104[0-9]%'                             THEN '61'  + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '6104[0-9]%'                               THEN '61'  + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '004407[0-9]%'                             THEN '44'  + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '4407[0-9]%'                               THEN '44'  + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '00810[789]0%'                             THEN '81'  + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '810[789]0%'                               THEN '81'  + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '0088609[0-9]%'                            THEN '886' + SUBSTRING(d3, 7, 50)
        WHEN d3 LIKE '88609[0-9]%'                              THEN '886' + SUBSTRING(d3, 5, 50)
        WHEN d3 LIKE '008201[0-9]%'                             THEN '82'  + SUBSTRING(d3, 6, 50)
        WHEN d3 LIKE '8201[0-9]%'                               THEN '82'  + SUBSTRING(d3, 4, 50)
        WHEN d3 LIKE '00[1-9]%'                                 THEN SUBSTRING(d3, 3, 50)
        ELSE d3
    END AS VARCHAR(60)) AS hp3
INTO #stage_hp
FROM #hp_raw;

DROP TABLE IF EXISTS #hp_raw;


-- ============================================================================
-- STEP 3: Skor 3 kolom sejajar & langsung agregasi unik per CIF -> #cif_hp
-- ============================================================================
SELECT
    cif,
    CASE
        WHEN mf1 >= mf2 AND mf1 >= mf3 THEN mf1
        WHEN mf2 >= mf3                THEN mf2
        ELSE                                mf3
    END AS hp_flag
INTO #cif_hp
FROM (
    SELECT
        cif,

        -- Skor Kolom 1 (hp1)
        MAX(CASE
            WHEN empty1 = 1 THEN 0
            WHEN bad1 = 1 OR hp1 = '' OR hp1 LIKE '%[^0-9]%' OR LEN(hp1) < 10 OR LEN(hp1) > 15 THEN 1
            -- Dummy hanya jika SELURUH digit sama, atau angka urut penuh (nomor cantik 0895378888888 / 08155555558 tetap LOLOS)
            WHEN (LEFT(hp1, 1) = RIGHT(hp1, 1) AND REPLACE(hp1, LEFT(hp1, 1), '') = '')
                 OR hp1 LIKE '%12345678%' OR hp1 LIKE '%23456789%' OR hp1 LIKE '%98765432%' OR hp1 LIKE '%87654321%'
                 OR hp1 IN ('0812345678', '08123456789', '081234567890', '0898765432', '08987654321', '089876543210') THEN 1
            WHEN LEFT(hp1, 1) = '0' THEN
                CASE
                    WHEN hp1 NOT LIKE '08[1-9][0-9]%' OR LEN(hp1) NOT BETWEEN 10 AND 14 THEN 1
                    -- Invalid jika SELURUH digit selain prefix provider (posisi 5 dst.) sama semua (misal 081200000000 / 081288888888)
                    WHEN SUBSTRING(hp1, 5, 1) = RIGHT(hp1, 1) AND REPLACE(SUBSTRING(hp1, 5, 20), SUBSTRING(hp1, 5, 1), '') = '' THEN 1
                    ELSE 2
                END
            -- Luar negeri: tolak jika seluruh digit subscriber setelah kode negara sama semua (misal +65 99999999 / +65 90000000)
            WHEN SUBSTRING(hp1, 4, 1) = RIGHT(hp1, 1) AND REPLACE(SUBSTRING(hp1, 4, 20), SUBSTRING(hp1, 4, 1), '') = '' THEN 1
            WHEN hp1 LIKE '65%'  THEN CASE WHEN hp1 LIKE '65[89]%'       AND LEN(hp1) = 10             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '60%'  THEN CASE WHEN hp1 LIKE '601[0-9]%'     AND LEN(hp1) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
            WHEN hp1 LIKE '852%' THEN CASE WHEN hp1 LIKE '852[456789]%'  AND LEN(hp1) = 11             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '61%'  THEN CASE WHEN hp1 LIKE '614%'          AND LEN(hp1) = 11             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '44%'  THEN CASE WHEN hp1 LIKE '447%'          AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '81%'  THEN CASE WHEN hp1 LIKE '81[789]0%'     AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '86%'  THEN CASE WHEN hp1 LIKE '861[3-9]%'     AND LEN(hp1) = 13             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '886%' THEN CASE WHEN hp1 LIKE '8869%'         AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '82%'  THEN CASE WHEN hp1 LIKE '821[016789]%'  AND LEN(hp1) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
            WHEN hp1 LIKE '91%'  THEN CASE WHEN hp1 LIKE '91[6-9]%'      AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '66%'  THEN CASE WHEN hp1 LIKE '66[689]%'      AND LEN(hp1) = 11             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '63%'  THEN CASE WHEN hp1 LIKE '639%'          AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '971%' THEN CASE WHEN hp1 LIKE '9715%'         AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '966%' THEN CASE WHEN hp1 LIKE '9665%'         AND LEN(hp1) = 12             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '49%'  THEN CASE WHEN hp1 LIKE '491[567]%'     AND LEN(hp1) BETWEEN 12 AND 13 THEN 2 ELSE 1 END
            WHEN hp1 LIKE '33%'  THEN CASE WHEN hp1 LIKE '33[67]%'       AND LEN(hp1) = 11             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '31%'  THEN CASE WHEN hp1 LIKE '316%'          AND LEN(hp1) = 11             THEN 2 ELSE 1 END
            WHEN hp1 LIKE '1%' AND LEN(hp1) = 11 THEN
                CASE WHEN hp1 LIKE '1800%' OR hp1 LIKE '1888%' OR hp1 LIKE '1877%' OR hp1 LIKE '1866%' OR hp1 LIKE '1855%' OR hp1 LIKE '1844%' OR hp1 LIKE '1833%' OR hp1 NOT LIKE '1[2-9][0-9][0-9][2-9]%' THEN 1 ELSE 2 END
            WHEN intl1 = 1 AND LEN(hp1) BETWEEN 10 AND 15 THEN 2
            ELSE 1
        END) AS mf1,

        -- Skor Kolom 2 (hp2)
        MAX(CASE
            WHEN empty2 = 1 THEN 0
            WHEN bad2 = 1 OR hp2 = '' OR hp2 LIKE '%[^0-9]%' OR LEN(hp2) < 10 OR LEN(hp2) > 15 THEN 1
            WHEN (LEFT(hp2, 1) = RIGHT(hp2, 1) AND REPLACE(hp2, LEFT(hp2, 1), '') = '')
                 OR hp2 LIKE '%12345678%' OR hp2 LIKE '%23456789%' OR hp2 LIKE '%98765432%' OR hp2 LIKE '%87654321%'
                 OR hp2 IN ('0812345678', '08123456789', '081234567890', '0898765432', '08987654321', '089876543210') THEN 1
            WHEN LEFT(hp2, 1) = '0' THEN
                CASE
                    WHEN hp2 NOT LIKE '08[1-9][0-9]%' OR LEN(hp2) NOT BETWEEN 10 AND 14 THEN 1
                    WHEN SUBSTRING(hp2, 5, 1) = RIGHT(hp2, 1) AND REPLACE(SUBSTRING(hp2, 5, 20), SUBSTRING(hp2, 5, 1), '') = '' THEN 1
                    ELSE 2
                END
            WHEN SUBSTRING(hp2, 4, 1) = RIGHT(hp2, 1) AND REPLACE(SUBSTRING(hp2, 4, 20), SUBSTRING(hp2, 4, 1), '') = '' THEN 1
            WHEN hp2 LIKE '65%'  THEN CASE WHEN hp2 LIKE '65[89]%'       AND LEN(hp2) = 10             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '60%'  THEN CASE WHEN hp2 LIKE '601[0-9]%'     AND LEN(hp2) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
            WHEN hp2 LIKE '852%' THEN CASE WHEN hp2 LIKE '852[456789]%'  AND LEN(hp2) = 11             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '61%'  THEN CASE WHEN hp2 LIKE '614%'          AND LEN(hp2) = 11             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '44%'  THEN CASE WHEN hp2 LIKE '447%'          AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '81%'  THEN CASE WHEN hp2 LIKE '81[789]0%'     AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '86%'  THEN CASE WHEN hp2 LIKE '861[3-9]%'     AND LEN(hp2) = 13             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '886%' THEN CASE WHEN hp2 LIKE '8869%'         AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '82%'  THEN CASE WHEN hp2 LIKE '821[016789]%'  AND LEN(hp2) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
            WHEN hp2 LIKE '91%'  THEN CASE WHEN hp2 LIKE '91[6-9]%'      AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '66%'  THEN CASE WHEN hp2 LIKE '66[689]%'      AND LEN(hp2) = 11             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '63%'  THEN CASE WHEN hp2 LIKE '639%'          AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '971%' THEN CASE WHEN hp2 LIKE '9715%'         AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '966%' THEN CASE WHEN hp2 LIKE '9665%'         AND LEN(hp2) = 12             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '49%'  THEN CASE WHEN hp2 LIKE '491[567]%'     AND LEN(hp2) BETWEEN 12 AND 13 THEN 2 ELSE 1 END
            WHEN hp2 LIKE '33%'  THEN CASE WHEN hp2 LIKE '33[67]%'       AND LEN(hp2) = 11             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '31%'  THEN CASE WHEN hp2 LIKE '316%'          AND LEN(hp2) = 11             THEN 2 ELSE 1 END
            WHEN hp2 LIKE '1%' AND LEN(hp2) = 11 THEN
                CASE WHEN hp2 LIKE '1800%' OR hp2 LIKE '1888%' OR hp2 LIKE '1877%' OR hp2 LIKE '1866%' OR hp2 LIKE '1855%' OR hp2 LIKE '1844%' OR hp2 LIKE '1833%' OR hp2 NOT LIKE '1[2-9][0-9][0-9][2-9]%' THEN 1 ELSE 2 END
            WHEN intl2 = 1 AND LEN(hp2) BETWEEN 10 AND 15 THEN 2
            ELSE 1
        END) AS mf2,

        -- Skor Kolom 3 (hp3)
        MAX(CASE
            WHEN empty3 = 1 THEN 0
            WHEN bad3 = 1 OR hp3 = '' OR hp3 LIKE '%[^0-9]%' OR LEN(hp3) < 10 OR LEN(hp3) > 15 THEN 1
            WHEN (LEFT(hp3, 1) = RIGHT(hp3, 1) AND REPLACE(hp3, LEFT(hp3, 1), '') = '')
                 OR hp3 LIKE '%12345678%' OR hp3 LIKE '%23456789%' OR hp3 LIKE '%98765432%' OR hp3 LIKE '%87654321%'
                 OR hp3 IN ('0812345678', '08123456789', '081234567890', '0898765432', '08987654321', '089876543210') THEN 1
            WHEN LEFT(hp3, 1) = '0' THEN
                CASE
                    WHEN hp3 NOT LIKE '08[1-9][0-9]%' OR LEN(hp3) NOT BETWEEN 10 AND 14 THEN 1
                    WHEN SUBSTRING(hp3, 5, 1) = RIGHT(hp3, 1) AND REPLACE(SUBSTRING(hp3, 5, 20), SUBSTRING(hp3, 5, 1), '') = '' THEN 1
                    ELSE 2
                END
            WHEN SUBSTRING(hp3, 4, 1) = RIGHT(hp3, 1) AND REPLACE(SUBSTRING(hp3, 4, 20), SUBSTRING(hp3, 4, 1), '') = '' THEN 1
            WHEN hp3 LIKE '65%'  THEN CASE WHEN hp3 LIKE '65[89]%'       AND LEN(hp3) = 10             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '60%'  THEN CASE WHEN hp3 LIKE '601[0-9]%'     AND LEN(hp3) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
            WHEN hp3 LIKE '852%' THEN CASE WHEN hp3 LIKE '852[456789]%'  AND LEN(hp3) = 11             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '61%'  THEN CASE WHEN hp3 LIKE '614%'          AND LEN(hp3) = 11             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '44%'  THEN CASE WHEN hp3 LIKE '447%'          AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '81%'  THEN CASE WHEN hp3 LIKE '81[789]0%'     AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '86%'  THEN CASE WHEN hp3 LIKE '861[3-9]%'     AND LEN(hp3) = 13             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '886%' THEN CASE WHEN hp3 LIKE '8869%'         AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '82%'  THEN CASE WHEN hp3 LIKE '821[016789]%'  AND LEN(hp3) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
            WHEN hp3 LIKE '91%'  THEN CASE WHEN hp3 LIKE '91[6-9]%'      AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '66%'  THEN CASE WHEN hp3 LIKE '66[689]%'      AND LEN(hp3) = 11             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '63%'  THEN CASE WHEN hp3 LIKE '639%'          AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '971%' THEN CASE WHEN hp3 LIKE '9715%'         AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '966%' THEN CASE WHEN hp3 LIKE '9665%'         AND LEN(hp3) = 12             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '49%'  THEN CASE WHEN hp3 LIKE '491[567]%'     AND LEN(hp3) BETWEEN 12 AND 13 THEN 2 ELSE 1 END
            WHEN hp3 LIKE '33%'  THEN CASE WHEN hp3 LIKE '33[67]%'       AND LEN(hp3) = 11             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '31%'  THEN CASE WHEN hp3 LIKE '316%'          AND LEN(hp3) = 11             THEN 2 ELSE 1 END
            WHEN hp3 LIKE '1%' AND LEN(hp3) = 11 THEN
                CASE WHEN hp3 LIKE '1800%' OR hp3 LIKE '1888%' OR hp3 LIKE '1877%' OR hp3 LIKE '1866%' OR hp3 LIKE '1855%' OR hp3 LIKE '1844%' OR hp3 LIKE '1833%' OR hp3 NOT LIKE '1[2-9][0-9][0-9][2-9]%' THEN 1 ELSE 2 END
            WHEN intl3 = 1 AND LEN(hp3) BETWEEN 10 AND 15 THEN 2
            ELSE 1
        END) AS mf3
    FROM #stage_hp
    GROUP BY cif
) g;

CREATE CLUSTERED INDEX IX_cif_hp ON #cif_hp(cif);
