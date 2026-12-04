/* ============================================================================
   VALIDASI NOMOR HP NASABAH DARI #base_hp (KOLOM cif, CFEADD) — FAST
   ============================================================================
   - Sumber     : #base_hp (kolom: cif, CFEADD; 1 CIF bisa >1 baris)
   - Logika     : 100% sama persis dengan ssms_cif_hp_hsbc.sql (versi 1 kolom):
       * STEP 1A: 95%+ sel bersih (tanpa huruf & tanpa ,;|/(:) langsung lewat fast-path
                  TRANSLATE 8 karakter ringan (nol PATINDEX).
       * STEP 1B: Khusus ~2-5% sel berlabel / multi-nomor (misal '0816931802(T)0816826911(T)',
                  'R: 081908959207 L:081283150196', '03177182688/+62818332688',
                  'S:0811367425, P: 0813487297'), ekstrak bagian ke-1 & ke-2 ke #hp_raw.
       * STEP 2 : Normalisasi prefix -> #stage_hp
                  (00628.., 62628.., 0628.., 6208.., typo +618.. Indo, serta IDD luar negeri).
       * STEP 3 : Skor 0/1/2 & agregasi unik per CIF -> #cif_hp(cif, hp_flag).
   - Skema Flag :
       * 0 = NULL / KOSONG (CFEADD kosong/NULL di semua baris CIF)
       * 1 = INVALID (telepon kantor/rumah/fax seperti 021/031/+65 6xxx/+852 2xxx, dummy all-zero
                      081200000000, urut 0812345678, E+, huruf/simbol tanpa nomor)
       * 2 = VALID (setidaknya punya 1 nomor HP Indo / luar negeri valid, termasuk nomor cantik
                    seperti 0817333333, 0811111119, 0818676767, 0895378888888, 08155555558)
   ============================================================================ */

SET NOCOUNT ON;

DROP TABLE IF EXISTS #hp_raw;
DROP TABLE IF EXISTS #hp_messy;
DROP TABLE IF EXISTS #hp_messy_split;
DROP TABLE IF EXISTS #stage_hp;
DROP TABLE IF EXISTS #cif_hp;


-- ============================================================================
-- STEP 1A: Fast-path 95%+ sel bersih (1x scan #base_hp, nol PATINDEX)
--          Sel yg mengandung huruf atau pemisah ,;|/(: diproses khusus di STEP 1B.
-- ============================================================================
SELECT
    cif,
    CASE WHEN CFEADD IS NULL OR LTRIM(RTRIM(TRANSLATE(CAST(CFEADD AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13), '   '))) = ''
              OR CAST(CFEADD AS VARCHAR(100)) LIKE '%[A-Za-z,;|/(:]%' THEN 1 ELSE 0 END AS is_empty,
    CASE WHEN CFEADD IS NOT NULL AND CAST(CFEADD AS VARCHAR(100)) NOT LIKE '%[A-Za-z,;|/(:]%'
              AND (CFEADD LIKE '%+%' OR LTRIM(CAST(CFEADD AS VARCHAR(100))) LIKE '00[1-9]%') THEN 1 ELSE 0 END AS is_intl,
    CAST(0 AS INT) AS is_bad,
    CAST(CASE
        WHEN CFEADD IS NULL OR CAST(CFEADD AS VARCHAR(100)) LIKE '%[A-Za-z,;|/(:]%' THEN ''
        ELSE REPLACE(TRANSLATE(CAST(CFEADD AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13) + '+-.) ', '        '), ' ', '')
    END AS VARCHAR(60)) AS hp_d
INTO #hp_raw
FROM #base_hp
WHERE cif IS NOT NULL;


-- ============================================================================
-- STEP 1B: Khusus ~2-5% sel yg berisi label / multi-nomor (huruf atau , ; | / ( :)
--          Pisahkan otomatis bagian ke-1 & bagian ke-2 lalu masukkan ke #hp_raw.
-- ============================================================================
SELECT
    cif,
    raw_val,
    PATINDEX('%[0-9]%', raw_val) AS d0,
    CASE
        WHEN PATINDEX('%[0-9]%', raw_val) > 0
        THEN PATINDEX('%[A-Za-z,;|/(:]%', SUBSTRING(raw_val, PATINDEX('%[0-9]%', raw_val) + 7, 100))
        ELSE 0
    END AS sep1
INTO #hp_messy
FROM (
    SELECT cif, LTRIM(RTRIM(TRANSLATE(CAST(CFEADD AS VARCHAR(100)), CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS raw_val
    FROM #base_hp
    WHERE cif IS NOT NULL
      AND CFEADD IS NOT NULL
      AND CAST(CFEADD AS VARCHAR(100)) LIKE '%[A-Za-z,;|/(:]%'
) m
WHERE raw_val <> '';

SELECT
    cif,
    raw_val,
    CASE
        WHEN d0 > 0 AND sep1 > 0 THEN LEFT(raw_val, d0 + 6 + sep1 - 1)
        ELSE raw_val
    END AS p1,
    CASE
        WHEN d0 > 0 AND sep1 > 0 AND PATINDEX('%[0-9]%', SUBSTRING(raw_val, d0 + 6 + sep1, 100)) > 0
        THEN CASE
            WHEN PATINDEX('%[A-Za-z,;|/(:]%', SUBSTRING(SUBSTRING(raw_val, d0 + 6 + sep1, 100), PATINDEX('%[0-9]%', SUBSTRING(raw_val, d0 + 6 + sep1, 100)) + 7, 100)) > 0
            THEN LEFT(SUBSTRING(raw_val, d0 + 6 + sep1, 100),
                      PATINDEX('%[0-9]%', SUBSTRING(raw_val, d0 + 6 + sep1, 100)) + 6
                      + PATINDEX('%[A-Za-z,;|/(:]%', SUBSTRING(SUBSTRING(raw_val, d0 + 6 + sep1, 100), PATINDEX('%[0-9]%', SUBSTRING(raw_val, d0 + 6 + sep1, 100)) + 7, 100)) - 1)
            ELSE SUBSTRING(raw_val, d0 + 6 + sep1, 100)
        END
        ELSE ''
    END AS p2
INTO #hp_messy_split
FROM #hp_messy;

DROP TABLE IF EXISTS #hp_messy;

-- Masukkan bagian ke-1 & bagian ke-2 (jika ada) ke #hp_raw
INSERT INTO #hp_raw (cif, is_empty, is_intl, is_bad, hp_d)
SELECT
    cif,
    0 AS is_empty,
    CASE WHEN p1 LIKE '%+%' OR LTRIM(p1) LIKE '00[1-9]%' OR LTRIM(p1) LIKE '(00[1-9]%' THEN 1 ELSE 0 END AS is_intl,
    CASE WHEN raw_val LIKE '%[0-9][Ee][+-][0-9]%' OR UPPER(p1) LIKE '%FAX%' OR UPPER(p1) LIKE '%FAKS%' THEN 1 ELSE 0 END AS is_bad,
    CAST(REPLACE(TRANSLATE(
        p1,
        ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(85)
    ), ' ', '') AS VARCHAR(60)) AS hp_d
FROM #hp_messy_split

UNION ALL

SELECT
    cif,
    0 AS is_empty,
    CASE WHEN p2 LIKE '%+%' OR LTRIM(p2) LIKE '00[1-9]%' OR LTRIM(p2) LIKE '(00[1-9]%' THEN 1 ELSE 0 END AS is_intl,
    CASE WHEN p2 LIKE '%[0-9][Ee][+-][0-9]%' OR UPPER(p2) LIKE '%FAX%' OR UPPER(p2) LIKE '%FAKS%' THEN 1 ELSE 0 END AS is_bad,
    CAST(REPLACE(TRANSLATE(
        p2,
        ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(85)
    ), ' ', '') AS VARCHAR(60)) AS hp_d
FROM #hp_messy_split
WHERE p2 <> '';

DROP TABLE IF EXISTS #hp_messy_split;


-- ============================================================================
-- STEP 2: Normalisasi prefix (00628.., 62628.., 0628.., typo +618.., IDD) -> #stage_hp
-- ============================================================================
SELECT
    cif,
    is_empty,
    is_intl,
    is_bad,
    CAST(CASE
        WHEN hp_d = ''                                              THEN ''
        WHEN hp_d LIKE '000620[1-9]%'                               THEN '0' + SUBSTRING(hp_d, 7, 50)
        WHEN hp_d LIKE '00062[1-9]%'                                THEN '0' + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '0062620[1-9]%'                              THEN '0' + SUBSTRING(hp_d, 8, 50)
        WHEN hp_d LIKE '006262[1-9]%'                               THEN '0' + SUBSTRING(hp_d, 7, 50)
        WHEN hp_d LIKE '00620[1-9]%'                                THEN '0' + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '0062[1-9]%'                                 THEN '0' + SUBSTRING(hp_d, 5, 50)
        WHEN hp_d LIKE '06262[1-9]%'                                THEN '0' + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '62620[1-9]%'                                THEN '0' + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '6262[1-9]%'                                 THEN '0' + SUBSTRING(hp_d, 5, 50)
        WHEN hp_d LIKE '0620[1-9]%'                                 THEN '0' + SUBSTRING(hp_d, 5, 50)
        WHEN hp_d LIKE '062[1-9]%'                                  THEN '0' + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '620[1-9]%' AND LEN(hp_d) >= 9               THEN '0' + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '62[1-9]%'  AND LEN(hp_d) >= 9               THEN '0' + SUBSTRING(hp_d, 3, 50)
        -- Typo kode negara +61 utk HP Indo (misal +6181295800477; telp Australia max 11 digit & tidak ada +61 81)
        WHEN hp_d LIKE '6108[1-9]%' AND LEN(hp_d) BETWEEN 13 AND 16 THEN '0' + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '618[1-9]%'  AND (LEN(hp_d) BETWEEN 12 AND 15 OR (LEN(hp_d) = 11 AND hp_d LIKE '6181[1-9]%'))
                                                                    THEN '0' + SUBSTRING(hp_d, 3, 50)
        WHEN is_intl = 0 AND hp_d LIKE '008[1-9]%'
             AND hp_d NOT LIKE '0081[03789]%' AND hp_d NOT LIKE '0082[012]%'
             AND hp_d NOT LIKE '0085[23]%'    AND hp_d NOT LIKE '0086%' AND hp_d NOT LIKE '00886%'
             AND LEN(hp_d) BETWEEN 11 AND 15                        THEN '0' + SUBSTRING(hp_d, 3, 50)
        WHEN is_intl = 0 AND hp_d LIKE '8[1-9]%' AND LEN(hp_d) BETWEEN 9 AND 12 THEN '0' + hp_d
        WHEN hp_d LIKE '006001[0-9]%'                               THEN '60'  + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '6001[0-9]%'                                 THEN '60'  + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '006104[0-9]%'                               THEN '61'  + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '6104[0-9]%'                                 THEN '61'  + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '004407[0-9]%'                               THEN '44'  + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '4407[0-9]%'                                 THEN '44'  + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '00810[789]0%'                               THEN '81'  + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '810[789]0%'                                 THEN '81'  + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '0088609[0-9]%'                              THEN '886' + SUBSTRING(hp_d, 7, 50)
        WHEN hp_d LIKE '88609[0-9]%'                                THEN '886' + SUBSTRING(hp_d, 5, 50)
        WHEN hp_d LIKE '008201[0-9]%'                               THEN '82'  + SUBSTRING(hp_d, 6, 50)
        WHEN hp_d LIKE '8201[0-9]%'                                 THEN '82'  + SUBSTRING(hp_d, 4, 50)
        WHEN hp_d LIKE '00[1-9]%'                                   THEN SUBSTRING(hp_d, 3, 50)
        ELSE hp_d
    END AS VARCHAR(60)) AS hp_clean
INTO #stage_hp
FROM #hp_raw;

DROP TABLE IF EXISTS #hp_raw;


-- ============================================================================
-- STEP 3: Skor 0/1/2 & agregasi unik per CIF -> #cif_hp
-- ============================================================================
SELECT
    cif,
    MAX(CASE
        WHEN is_empty = 1 THEN 0
        WHEN is_bad = 1 OR hp_clean = '' OR hp_clean LIKE '%[^0-9]%' OR LEN(hp_clean) < 10 OR LEN(hp_clean) > 15 THEN 1
        WHEN (LEFT(hp_clean, 1) = RIGHT(hp_clean, 1) AND REPLACE(hp_clean, LEFT(hp_clean, 1), '') = '')
             OR hp_clean LIKE '%12345678%' OR hp_clean LIKE '%23456789%' OR hp_clean LIKE '%98765432%' OR hp_clean LIKE '%87654321%'
             OR hp_clean IN ('0812345678', '08123456789', '081234567890', '0898765432', '08987654321', '089876543210') THEN 1
        WHEN LEFT(hp_clean, 1) = '0' THEN
            CASE
                WHEN hp_clean NOT LIKE '08[1-9][0-9]%' OR LEN(hp_clean) NOT BETWEEN 10 AND 14 THEN 1
                -- shortcut: hanya tolak subscriber all-zero (081200000000) agar nomor cantik VIP (misal 0817333333) tetap valid
                WHEN SUBSTRING(hp_clean, 5, 20) NOT LIKE '%[^0]%' THEN 1
                ELSE 2
            END
        WHEN SUBSTRING(hp_clean, 4, 20) NOT LIKE '%[^0]%' THEN 1
        WHEN hp_clean LIKE '65%'  THEN CASE WHEN hp_clean LIKE '65[89]%'       AND LEN(hp_clean) = 10             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '60%'  THEN CASE WHEN hp_clean LIKE '601[0-9]%'     AND LEN(hp_clean) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '852%' THEN CASE WHEN hp_clean LIKE '852[456789]%'  AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '61%'  THEN CASE WHEN hp_clean LIKE '614%'          AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '44%'  THEN CASE WHEN hp_clean LIKE '447%'          AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '81%'  THEN CASE WHEN hp_clean LIKE '81[789]0%'     AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '86%'  THEN CASE WHEN hp_clean LIKE '861[3-9]%'     AND LEN(hp_clean) = 13             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '886%' THEN CASE WHEN hp_clean LIKE '8869%'         AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '82%'  THEN CASE WHEN hp_clean LIKE '821[016789]%'  AND LEN(hp_clean) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '91%'  THEN CASE WHEN hp_clean LIKE '91[6-9]%'      AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '66%'  THEN CASE WHEN hp_clean LIKE '66[689]%'      AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '63%'  THEN CASE WHEN hp_clean LIKE '639%'          AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '971%' THEN CASE WHEN hp_clean LIKE '9715%'         AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '966%' THEN CASE WHEN hp_clean LIKE '9665%'         AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '49%'  THEN CASE WHEN hp_clean LIKE '491[567]%'     AND LEN(hp_clean) BETWEEN 12 AND 13 THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '33%'  THEN CASE WHEN hp_clean LIKE '33[67]%'       AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '31%'  THEN CASE WHEN hp_clean LIKE '316%'          AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
        WHEN hp_clean LIKE '1%' AND LEN(hp_clean) = 11 THEN
            CASE WHEN hp_clean LIKE '1800%' OR hp_clean LIKE '1888%' OR hp_clean LIKE '1877%' OR hp_clean LIKE '1866%' OR hp_clean LIKE '1855%' OR hp_clean LIKE '1844%' OR hp_clean LIKE '1833%' OR hp_clean NOT LIKE '1[2-9][0-9][0-9][2-9]%' THEN 1 ELSE 2 END
        WHEN is_intl = 1 AND LEN(hp_clean) BETWEEN 10 AND 15 THEN 2
        ELSE 1
    END) AS hp_flag
INTO #cif_hp
FROM #stage_hp
GROUP BY cif;

CREATE CLUSTERED INDEX IX_cif_hp ON #cif_hp(cif);
