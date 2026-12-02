/* ============================================================================
   VALIDASI NOMOR HP NASABAH (INDO & LUAR NEGERI) DARI #base_hsbc — FAST 3.7M+ ROWS
   ============================================================================
   - Sumber     : #base_hsbc (kolom cif, ZBTENO, ZBTEN2, ZBTEN3; ~3.7 juta baris)
   - Arsitektur :
       1. Dedup kombinasi (cif, ZBTENO, ZBTEN2, ZBTEN3) -> 1x baca #base_hsbc
       2. Kumpulkan HANYA nilai nomor unik non-kosong ke kamus -> pangkas ~11 juta sel
          jadi ratusan ribu nomor unik saja
       3. Bersihkan non-angka, normalkan prefix (00628, 62628, 0628, dll.), & beri skor
          di kamus unik menggunakan SELECT INTO (NOL UPDATE -> minimally logged & cepat)
       4. Simpan kamus hasil ke #stage_hp + Hash Join balik ke CIF -> #cif_hp(cif, hp_flag)
   - Skema Flag :
       * 0 = NULL / KOSONG (ketiga kolom ZBTENO, ZBTEN2, ZBTEN3 kosong/NULL di semua baris CIF)
       * 1 = INVALID (telepon kantor/rumah/fax seperti 021xxx / +65 6xxx / +852 2xxx,
                      kode area saja seperti 021, dummy/urut seperti 0812345678, E+, huruf/simbol)
       * 2 = VALID (setidaknya punya 1 nomor HP Indo / luar negeri yang valid)
   ============================================================================ */

SET NOCOUNT ON;

DROP TABLE IF EXISTS #base_dedup;
DROP TABLE IF EXISTS #hp_dict;
DROP TABLE IF EXISTS #hp_s1;
DROP TABLE IF EXISTS #hp_s2;
DROP TABLE IF EXISTS #hp_s3;
DROP TABLE IF EXISTS #stage_hp;
DROP TABLE IF EXISTS #cif_hp;


-- ============================================================================
-- STEP 1: Baca #base_hsbc HANYA 1X & susutkan baris duplikat per CIF
-- ============================================================================
SELECT DISTINCT
    cif,
    CAST(ZBTENO AS VARCHAR(100)) AS p1,
    CAST(ZBTEN2 AS VARCHAR(100)) AS p2,
    CAST(ZBTEN3 AS VARCHAR(100)) AS p3
INTO #base_dedup
FROM #base_hsbc
WHERE cif IS NOT NULL;


-- ============================================================================
-- STEP 2: Buat kamus nomor unik non-kosong (pangkas jutaan sel kembar/kosong)
-- ============================================================================
SELECT raw_hp
INTO #hp_dict
FROM (
    SELECT p1 AS raw_hp FROM #base_dedup WHERE p1 IS NOT NULL AND p1 <> ''
    UNION
    SELECT p2 AS raw_hp FROM #base_dedup WHERE p2 IS NOT NULL AND p2 <> ''
    UNION
    SELECT p3 AS raw_hp FROM #base_dedup WHERE p3 IS NOT NULL AND p3 <> ''
) u;


-- ============================================================================
-- STEP 3: Bersihkan karakter non-angka & normalkan prefix pada kamus unik saja
--         (Murni SELECT INTO tanpa UPDATE agar minimally logged di tempdb)
-- ============================================================================

-- 3A. Buang extension kantor (EXT/EKS), pilih nomor HP jika ada 2 nomor (/,;), & strip non-angka
SELECT
    raw_hp,
    CASE
        WHEN p_pick LIKE '+%' OR p_pick LIKE '(+%'
             OR p_pick LIKE '00[1-9]%' OR p_pick LIKE '(00[1-9]%'
        THEN 1 ELSE 0
    END AS has_intl,
    bad_raw,
    is_fixed_label,
    CAST(REPLACE(TRANSLATE(
        p_pick,
        ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(85)
    ), ' ', '') AS VARCHAR(60)) AS hp_d1
INTO #hp_s1
FROM (
    SELECT
        raw_hp,
        bad_raw,
        is_fixed_label,
        -- Jika ada 2 nomor dipisah /,; (misal "021-5551234 / 0812-8888-9999"), utamakan bagian yg punya HP
        CASE
            WHEN sep_pos > 0
                 AND p_part1 NOT LIKE '%08[1-9]%' AND p_part1 NOT LIKE '%628[1-9]%' AND p_part1 NOT LIKE '+%'
                 AND (p_part2 LIKE '%08[1-9]%' OR p_part2 LIKE '%628[1-9]%' OR LTRIM(p_part2) LIKE '+%')
            THEN LTRIM(RTRIM(p_part2))
            ELSE p_part1
        END AS p_pick
    FROM (
        SELECT
            raw_hp,
            bad_raw,
            is_fixed_label,
            PATINDEX('%[,;/]%', SUBSTRING(p_no_ext, 9, 100)) AS sep_pos,
            CASE
                WHEN PATINDEX('%[,;/]%', SUBSTRING(p_no_ext, 9, 100)) > 0
                THEN LEFT(p_no_ext, 7 + PATINDEX('%[,;/]%', SUBSTRING(p_no_ext, 9, 100)))
                ELSE p_no_ext
            END AS p_part1,
            CASE
                WHEN PATINDEX('%[,;/]%', SUBSTRING(p_no_ext, 9, 100)) > 0
                THEN SUBSTRING(p_no_ext, 9 + PATINDEX('%[,;/]%', SUBSTRING(p_no_ext, 9, 100)), 100)
                ELSE ''
            END AS p_part2
        FROM (
            SELECT
                raw_hp,
                p_trim,
                CASE
                    WHEN p_trim LIKE '%[0-9][Ee][+-][0-9]%'
                         OR ' ' + p_up + ' ' LIKE '% FAX%' OR ' ' + p_up + ' ' LIKE '% FAKS%'
                         OR ' ' + p_up + ' ' LIKE '% FACSIMILE%' OR ' ' + p_up + ' ' LIKE '% PAGER%'
                    THEN 1 ELSE 0
                END AS bad_raw,
                CASE
                    WHEN (p_up LIKE '%KANTOR%' OR p_up LIKE '%OFFICE%' OR p_up LIKE '%WORK%'
                          OR p_up LIKE '%RUMAH%' OR p_up LIKE '%HOME%' OR p_up LIKE '%FIXED%')
                         AND p_up NOT LIKE '%HP%' AND p_up NOT LIKE '%MOB%'
                         AND p_up NOT LIKE '%CELL%' AND p_up NOT LIKE '%WA%' AND p_up NOT LIKE '%SEL%'
                    THEN 1 ELSE 0
                END AS is_fixed_label,
                CASE
                    WHEN PATINDEX('%[ /.;,(]EXT[ .:0-9]%', p_up + ' ') > 0
                    THEN LEFT(p_trim, PATINDEX('%[ /.;,(]EXT[ .:0-9]%', p_up + ' ') - 1)
                    WHEN PATINDEX('%[ /.;,(]EKS[ .:0-9]%', p_up + ' ') > 0
                    THEN LEFT(p_trim, PATINDEX('%[ /.;,(]EKS[ .:0-9]%', p_up + ' ') - 1)
                    ELSE p_trim
                END AS p_no_ext
            FROM (
                SELECT
                    raw_hp,
                    LTRIM(RTRIM(TRANSLATE(raw_hp, CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS p_trim,
                    UPPER(LTRIM(RTRIM(TRANSLATE(raw_hp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS p_up
                FROM #hp_dict
            ) t0
        ) t1
    ) t2
) t3;

DROP TABLE IF EXISTS #hp_dict;


-- 3B. Normalisasi prefix Indonesia berantakan (00628.., 62628.., 0628.., 6208.., 628.., 812..) & strip IDD '00'
SELECT
    raw_hp,
    has_intl,
    bad_raw,
    is_fixed_label,
    CAST(CASE
        WHEN hp_d1 = ''                                              THEN ''
        WHEN hp_d1 LIKE '000620[1-9]%'                               THEN '0' + SUBSTRING(hp_d1, 7, 50)
        WHEN hp_d1 LIKE '00062[1-9]%'                                THEN '0' + SUBSTRING(hp_d1, 6, 50)
        WHEN hp_d1 LIKE '0062620[1-9]%'                              THEN '0' + SUBSTRING(hp_d1, 8, 50)
        WHEN hp_d1 LIKE '006262[1-9]%'                               THEN '0' + SUBSTRING(hp_d1, 7, 50)
        WHEN hp_d1 LIKE '00620[1-9]%'                                THEN '0' + SUBSTRING(hp_d1, 6, 50)
        WHEN hp_d1 LIKE '0062[1-9]%'                                 THEN '0' + SUBSTRING(hp_d1, 5, 50)
        WHEN hp_d1 LIKE '06262[1-9]%'                                THEN '0' + SUBSTRING(hp_d1, 6, 50)
        WHEN hp_d1 LIKE '62620[1-9]%'                                THEN '0' + SUBSTRING(hp_d1, 6, 50)
        WHEN hp_d1 LIKE '6262[1-9]%'                                 THEN '0' + SUBSTRING(hp_d1, 5, 50)
        WHEN hp_d1 LIKE '0620[1-9]%'                                 THEN '0' + SUBSTRING(hp_d1, 5, 50)
        WHEN hp_d1 LIKE '062[1-9]%'                                  THEN '0' + SUBSTRING(hp_d1, 4, 50)
        WHEN hp_d1 LIKE '620[1-9]%' AND LEN(hp_d1) >= 9              THEN '0' + SUBSTRING(hp_d1, 4, 50)
        WHEN hp_d1 LIKE '62[1-9]%'  AND LEN(hp_d1) >= 9              THEN '0' + SUBSTRING(hp_d1, 3, 50)
        WHEN has_intl = 0 AND hp_d1 LIKE '008[1-9]%'
             AND hp_d1 NOT LIKE '0081[03789]%' AND hp_d1 NOT LIKE '0082[012]%'
             AND hp_d1 NOT LIKE '0085[23]%'    AND hp_d1 NOT LIKE '0086%' AND hp_d1 NOT LIKE '00886%'
             AND LEN(hp_d1) BETWEEN 11 AND 15                        THEN '0' + SUBSTRING(hp_d1, 3, 50)
        WHEN has_intl = 0 AND hp_d1 LIKE '8[1-9]%'
             AND LEN(hp_d1) BETWEEN 9 AND 12                         THEN '0' + hp_d1
        WHEN hp_d1 LIKE '00[1-9]%'                                   THEN SUBSTRING(hp_d1, 3, 50)
        ELSE hp_d1
    END AS VARCHAR(60)) AS hp_d2
INTO #hp_s2
FROM #hp_s1;

DROP TABLE IF EXISTS #hp_s1;


-- 3C. Bersihkan angka '0' trunk domestik setelah kode negara luar negeri (+60 012.., +61 04.., +44 07..)
SELECT
    raw_hp,
    has_intl,
    bad_raw,
    is_fixed_label,
    CAST(CASE
        WHEN hp_d2 = '' OR LEFT(hp_d2, 1) = '0' THEN hp_d2
        WHEN hp_d2 LIKE '6001[0-9]%'            THEN '60'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '6104[0-9]%'            THEN '61'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '4407[0-9]%'            THEN '44'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '810[789]0%'            THEN '81'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '88609[0-9]%'           THEN '886' + SUBSTRING(hp_d2, 5, 50)
        WHEN hp_d2 LIKE '8201[0-9]%'            THEN '82'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '660[689][0-9]%'        THEN '66'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '6309[0-9]%'            THEN '63'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '4901[567]%'            THEN '49'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '330[67][0-9]%'         THEN '33'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '3106[0-9]%'            THEN '31'  + SUBSTRING(hp_d2, 4, 50)
        WHEN hp_d2 LIKE '97105[0-9]%'           THEN '971' + SUBSTRING(hp_d2, 5, 50)
        ELSE hp_d2
    END AS VARCHAR(60)) AS hp_clean
INTO #hp_s3
FROM #hp_s2;

DROP TABLE IF EXISTS #hp_s2;


-- 3D. Klasifikasi hp_flag (0 = NULL/KOSONG, 1 = INVALID / BUKAN HP, 2 = VALID HP) -> #stage_hp
SELECT
    raw_hp,
    hp_clean,
    CASE
        -- [0] Hanya whitespace / tab / newline
        WHEN LTRIM(RTRIM(TRANSLATE(raw_hp, CHAR(9) + CHAR(10) + CHAR(13), '   '))) = ''
                                                                                    THEN 0

        -- [1] INVALID UMUM: scientific notation/FAX, tanpa angka, karakter non-ASCII tersisa, panjang <10 / >15 (misal '021')
        WHEN bad_raw = 1
             OR hp_clean = ''
             OR hp_clean LIKE '%[^0-9]%'
             OR LEN(hp_clean) < 10 OR LEN(hp_clean) > 15                            THEN 1

        -- [1] INVALID POLA DUMMY / BERULANG / URUT (misal 0812345678, 08120000000, 1111111111)
        WHEN (LEFT(hp_clean, 1) = RIGHT(hp_clean, 1) AND REPLACE(hp_clean, LEFT(hp_clean, 1), '') = '')
             OR hp_clean LIKE '%000000%'
             OR hp_clean LIKE '%1111111%' OR hp_clean LIKE '%2222222%' OR hp_clean LIKE '%3333333%'
             OR hp_clean LIKE '%4444444%' OR hp_clean LIKE '%5555555%' OR hp_clean LIKE '%6666666%'
             OR hp_clean LIKE '%7777777%' OR hp_clean LIKE '%8888888%' OR hp_clean LIKE '%9999999%'
             OR hp_clean LIKE '%12345678%' OR hp_clean LIKE '%23456789%'
             OR hp_clean LIKE '%98765432%' OR hp_clean LIKE '%87654321%'
             OR hp_clean IN ('0812345678', '08123456789', '081234567890', '0898765432', '08987654321', '089876543210')
                                                                                    THEN 1

        -- [INDO] Diawali '0': WAJIB '08[1-9]...' (bukan 021/022/031 kantor/rumah & bukan 0800/0804/0809 toll-free)
        WHEN LEFT(hp_clean, 1) = '0' THEN
            CASE
                WHEN hp_clean NOT LIKE '08[1-9][0-9]%'                              THEN 1
                WHEN LEN(hp_clean) NOT BETWEEN 10 AND 14                            THEN 1
                WHEN SUBSTRING(hp_clean, 5, 1) = RIGHT(hp_clean, 1)
                     AND REPLACE(SUBSTRING(hp_clean, 5, 20), SUBSTRING(hp_clean, 5, 1), '') = ''
                                                                                    THEN 1
                WHEN SUBSTRING(hp_clean, 5, 2) = RIGHT(hp_clean, 2)
                     AND REPLACE(SUBSTRING(hp_clean, 5, 20), SUBSTRING(hp_clean, 5, 2), '') = ''
                                                                                    THEN 1
                ELSE 2
            END

        -- [LUAR NEGERI] Cek prefix mobile vs landline/kantor per negara utama HSBC:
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
            CASE
                WHEN hp_clean LIKE '1800%' OR hp_clean LIKE '1888%' OR hp_clean LIKE '1877%'
                     OR hp_clean LIKE '1866%' OR hp_clean LIKE '1855%' OR hp_clean LIKE '1844%' OR hp_clean LIKE '1833%'
                     OR hp_clean NOT LIKE '1[2-9][0-9][0-9][2-9]%'
                     OR is_fixed_label = 1                                          THEN 1
                ELSE 2
            END
        WHEN has_intl = 1 AND is_fixed_label = 0 AND LEN(hp_clean) BETWEEN 10 AND 15
                                                                                    THEN 2
        ELSE 1
    END AS hp_flag
INTO #stage_hp
FROM #hp_s3;

DROP TABLE IF EXISTS #hp_s3;
CREATE CLUSTERED INDEX IX_stage_hp ON #stage_hp(raw_hp);


-- ============================================================================
-- STEP 4: Join balik ke #base_dedup (murni equi-join paralel) & agregasi unik per CIF -> #cif_hp
-- ============================================================================
SELECT
    b.cif,
    MAX(
        CASE
            WHEN COALESCE(s1.hp_flag, 0) >= COALESCE(s2.hp_flag, 0)
                 AND COALESCE(s1.hp_flag, 0) >= COALESCE(s3.hp_flag, 0) THEN COALESCE(s1.hp_flag, 0)
            WHEN COALESCE(s2.hp_flag, 0) >= COALESCE(s3.hp_flag, 0)     THEN COALESCE(s2.hp_flag, 0)
            ELSE                                                             COALESCE(s3.hp_flag, 0)
        END
    ) AS hp_flag
INTO #cif_hp
FROM #base_dedup b
LEFT JOIN #stage_hp s1 ON s1.raw_hp = b.p1
LEFT JOIN #stage_hp s2 ON s2.raw_hp = b.p2
LEFT JOIN #stage_hp s3 ON s3.raw_hp = b.p3
GROUP BY b.cif;

DROP TABLE IF EXISTS #base_dedup;
CREATE CLUSTERED INDEX IX_cif_hp ON #cif_hp(cif);
