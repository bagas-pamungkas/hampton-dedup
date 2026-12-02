/* ============================================================================
   VALIDASI NOMOR HP NASABAH (INDO & LUAR NEGERI) DARI #base_hsbc
   ============================================================================
   - Sumber     : #base_hsbc (kolom cif, ZBTENO, ZBTEN2, ZBTEN3; 1 CIF bisa >1 baris)
   - Staging    : #stage_hp (level baris/kolom beserta hasil pembersihan hp_clean & hp_flag)
   - Output     : #cif_hp (cif, hp_flag) -> 1 baris unik per CIF (MAX = best-status wins)
   - Skema Flag :
       * 0 = NULL / KOSONG (ketiga kolom ZBTENO, ZBTEN2, ZBTEN3 kosong/NULL di semua baris CIF)
       * 1 = INVALID (hanya berisi telepon kantor/rumah/fax seperti 021xxx / +65 6xxx / +852 2xxx,
                      kode area saja seperti 021, dummy/urut seperti 0812345678, E+, huruf/simbol)
       * 2 = VALID (setidaknya punya 1 nomor HP Indo / luar negeri yang valid)
   ============================================================================ */

SET NOCOUNT ON;

DROP TABLE IF EXISTS #stage_hp;
DROP TABLE IF EXISTS #cif_hp;

-- 1. Unpivot ZBTENO, ZBTEN2, ZBTEN3 tanpa CROSS APPLY + bersihkan karakter non-angka (1x TRANSLATE)
SELECT
    u.cif,
    u.src_col,
    u.raw_hp,
    u.has_intl,
    u.bad_raw,
    u.is_fixed_label,
    CAST(REPLACE(TRANSLATE(
        u.p_cut,
        ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(85)
    ), ' ', '') AS VARCHAR(60)) AS hp_clean,
    CAST(0 AS INT) AS hp_flag
INTO #stage_hp
FROM (
    SELECT
        r.cif,
        r.src_col,
        r.raw_hp,
        CASE
            WHEN r.p_trim LIKE '+%' OR r.p_trim LIKE '(+%'
                 OR r.p_trim LIKE '00[1-9]%' OR r.p_trim LIKE '(00[1-9]%'
            THEN 1 ELSE 0
        END AS has_intl,
        CASE
            WHEN r.p_trim LIKE '%[0-9][Ee][+-][0-9]%'
                 OR ' ' + r.p_up + ' ' LIKE '% FAX%' OR ' ' + r.p_up + ' ' LIKE '% FAKS%'
                 OR ' ' + r.p_up + ' ' LIKE '% FACSIMILE%' OR ' ' + r.p_up + ' ' LIKE '% PAGER%'
            THEN 1 ELSE 0
        END AS bad_raw,
        CASE
            WHEN (r.p_up LIKE '%KANTOR%' OR r.p_up LIKE '%OFFICE%' OR r.p_up LIKE '%WORK%'
                  OR r.p_up LIKE '%RUMAH%' OR r.p_up LIKE '%HOME%' OR r.p_up LIKE '%FIXED%')
                 AND r.p_up NOT LIKE '%HP%' AND r.p_up NOT LIKE '%MOB%'
                 AND r.p_up NOT LIKE '%CELL%' AND r.p_up NOT LIKE '%WA%' AND r.p_up NOT LIKE '%SEL%'
            THEN 1 ELSE 0
        END AS is_fixed_label,
        -- Potong nomor kedua jika ada pemisah /,; setelah digit ke-8 (agar 2 nomor HP tidak menyatu)
        CASE
            WHEN PATINDEX('%[,;/]%', SUBSTRING(r.p_no_ext, 9, 100)) > 0
            THEN LEFT(r.p_no_ext, 7 + PATINDEX('%[,;/]%', SUBSTRING(r.p_no_ext, 9, 100)))
            ELSE r.p_no_ext
        END AS p_cut
    FROM (
        SELECT
            b.cif,
            b.src_col,
            b.raw_hp,
            b.p_trim,
            b.p_up,
            -- Buang extension kantor (EXT / EKS) di belakang nomor sebelum strip huruf
            CASE
                WHEN PATINDEX('%[ /.;,(]EXT[ .:0-9]%', b.p_up + ' ') > 0
                THEN LEFT(b.p_trim, PATINDEX('%[ /.;,(]EXT[ .:0-9]%', b.p_up + ' ') - 1)
                WHEN PATINDEX('%[ /.;,(]EKS[ .:0-9]%', b.p_up + ' ') > 0
                THEN LEFT(b.p_trim, PATINDEX('%[ /.;,(]EKS[ .:0-9]%', b.p_up + ' ') - 1)
                ELSE b.p_trim
            END AS p_no_ext
        FROM (
            SELECT
                cif,
                src_col,
                raw_hp,
                LTRIM(RTRIM(TRANSLATE(COALESCE(raw_hp, ''), CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS p_trim,
                UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_hp, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS p_up
            FROM (
                -- ZBTENO diambil semua agar seluruh CIF di #base_hsbc tetap masuk walaupun ketiganya NULL
                SELECT cif, CAST('ZBTENO' AS VARCHAR(10)) AS src_col, CAST(ZBTENO AS VARCHAR(100)) AS raw_hp
                FROM #base_hsbc
                WHERE cif IS NOT NULL

                UNION ALL

                SELECT cif, CAST('ZBTEN2' AS VARCHAR(10)) AS src_col, CAST(ZBTEN2 AS VARCHAR(100)) AS raw_hp
                FROM #base_hsbc
                WHERE cif IS NOT NULL AND ZBTEN2 IS NOT NULL

                UNION ALL

                SELECT cif, CAST('ZBTEN3' AS VARCHAR(10)) AS src_col, CAST(ZBTEN3 AS VARCHAR(100)) AS raw_hp
                FROM #base_hsbc
                WHERE cif IS NOT NULL AND ZBTEN3 IS NOT NULL
            ) raw_u
        ) b
    ) r
) u;

-- Jika 1 kolom berisi 2 nomor dipisah /,; (misal "021-5551234 / 0812-8888-9999"), ambil juga nomor keduanya
INSERT INTO #stage_hp (cif, src_col, raw_hp, has_intl, bad_raw, is_fixed_label, hp_clean, hp_flag)
SELECT
    cif,
    src_col + '_2',
    p2_trim,
    CASE WHEN p2_trim LIKE '+%' OR p2_trim LIKE '(+%' OR p2_trim LIKE '00[1-9]%' OR p2_trim LIKE '(00[1-9]%' THEN 1 ELSE 0 END,
    CASE WHEN p2_trim LIKE '%[0-9][Ee][+-][0-9]%' OR ' ' + UPPER(p2_trim) + ' ' LIKE '% FAX%' OR ' ' + UPPER(p2_trim) + ' ' LIKE '% FAKS%' THEN 1 ELSE 0 END,
    0,
    CAST(REPLACE(TRANSLATE(
        p2_trim,
        ' !"#$%&''()*+,-./:;<=>?@[\]^_`{|}~ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
        SPACE(85)
    ), ' ', '') AS VARCHAR(60)),
    0
FROM (
    SELECT
        cif,
        src_col,
        LTRIM(RTRIM(SUBSTRING(raw_hp, 8 + PATINDEX('%[,;/]%', SUBSTRING(raw_hp, 8, 100)), 100))) AS p2_trim
    FROM #stage_hp
    WHERE raw_hp IS NOT NULL
      AND PATINDEX('%[,;/]%', SUBSTRING(raw_hp, 8, 100)) > 0
) split2
WHERE p2_trim <> '';


-- 2. Normalisasi prefix berantakan (00628.., 62628.., 0628.., 6208.., 628.., 812.., serta IDD luar negeri)
UPDATE #stage_hp
SET hp_clean = CASE
    -- Prefix Indonesia berantakan -> normalkan semua ke '0...' (HP jadi '08...', telp kantor jadi '021...' dst.)
    WHEN hp_clean LIKE '000620[1-9]%'                              THEN '0' + SUBSTRING(hp_clean, 7, 50)
    WHEN hp_clean LIKE '00062[1-9]%'                               THEN '0' + SUBSTRING(hp_clean, 6, 50)
    WHEN hp_clean LIKE '0062620[1-9]%'                             THEN '0' + SUBSTRING(hp_clean, 8, 50)
    WHEN hp_clean LIKE '006262[1-9]%'                              THEN '0' + SUBSTRING(hp_clean, 7, 50)
    WHEN hp_clean LIKE '00620[1-9]%'                               THEN '0' + SUBSTRING(hp_clean, 6, 50)
    WHEN hp_clean LIKE '0062[1-9]%'                                THEN '0' + SUBSTRING(hp_clean, 5, 50)
    WHEN hp_clean LIKE '06262[1-9]%'                               THEN '0' + SUBSTRING(hp_clean, 6, 50)
    WHEN hp_clean LIKE '62620[1-9]%'                               THEN '0' + SUBSTRING(hp_clean, 6, 50)
    WHEN hp_clean LIKE '6262[1-9]%'                                THEN '0' + SUBSTRING(hp_clean, 5, 50)
    WHEN hp_clean LIKE '0620[1-9]%'                                THEN '0' + SUBSTRING(hp_clean, 5, 50)
    WHEN hp_clean LIKE '062[1-9]%'                                 THEN '0' + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '620[1-9]%' AND LEN(hp_clean) >= 9          THEN '0' + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '62[1-9]%'  AND LEN(hp_clean) >= 9          THEN '0' + SUBSTRING(hp_clean, 3, 50)
    -- Typo double-zero lokal (00812.., 00857..) yang bukan kode negara +81/+82/+852/+853/+86/+886
    WHEN has_intl = 0 AND hp_clean LIKE '008[1-9]%'
         AND hp_clean NOT LIKE '0081[03789]%' AND hp_clean NOT LIKE '0082[012]%'
         AND hp_clean NOT LIKE '0085[23]%'    AND hp_clean NOT LIKE '0086%' AND hp_clean NOT LIKE '00886%'
         AND LEN(hp_clean) BETWEEN 11 AND 15                       THEN '0' + SUBSTRING(hp_clean, 3, 50)
    -- HP Indonesia tanpa leading 0 (misal 81288889999) jika tidak diawali + / 00
    WHEN has_intl = 0 AND hp_clean LIKE '8[1-9]%'
         AND LEN(hp_clean) BETWEEN 9 AND 12                        THEN '0' + hp_clean
    -- Strip prefix internasional '00' untuk nomor luar negeri (0065.. -> 65.., 00852.. -> 852.., dst.)
    WHEN hp_clean LIKE '00[1-9]%'                                  THEN SUBSTRING(hp_clean, 3, 50)
    ELSE hp_clean
END
WHERE hp_clean <> '';

-- Bersihkan angka '0' trunk domestik setelah kode negara luar negeri (misal +60 012.., +61 04.., +44 07..)
UPDATE #stage_hp
SET hp_clean = CASE
    WHEN hp_clean LIKE '6001[0-9]%'     THEN '60'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '6104[0-9]%'     THEN '61'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '4407[0-9]%'     THEN '44'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '810[789]0%'     THEN '81'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '88609[0-9]%'    THEN '886' + SUBSTRING(hp_clean, 5, 50)
    WHEN hp_clean LIKE '8201[0-9]%'     THEN '82'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '660[689][0-9]%' THEN '66'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '6309[0-9]%'     THEN '63'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '4901[567]%'     THEN '49'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '330[67][0-9]%'  THEN '33'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '3106[0-9]%'     THEN '31'  + SUBSTRING(hp_clean, 4, 50)
    WHEN hp_clean LIKE '97105[0-9]%'    THEN '971' + SUBSTRING(hp_clean, 5, 50)
    ELSE hp_clean
END
WHERE hp_clean <> '' AND LEFT(hp_clean, 1) <> '0';


-- 3. Klasifikasi hp_flag (0 = NULL/KOSONG, 1 = INVALID / BUKAN HP, 2 = VALID HP INDO / LUAR NEGERI)
UPDATE #stage_hp
SET hp_flag = CASE
    -- [0] NULL / KOSONG
    WHEN raw_hp IS NULL OR LTRIM(RTRIM(TRANSLATE(raw_hp, CHAR(9) + CHAR(10) + CHAR(13), '   '))) = ''
                                                                                THEN 0

    -- [1] INVALID UMUM: scientific notation/FAX, tanpa angka, karakter aneh tersisa, panjang tidak wajar (misal '021')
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

    -- [INDO] Jika diawali '0': WAJIB '08[1-9]...' (bukan 021/022/031 kantor/rumah & bukan 0800/0804/0809 toll-free)
    WHEN LEFT(hp_clean, 1) = '0' THEN
        CASE
            WHEN hp_clean NOT LIKE '08[1-9][0-9]%'                              THEN 1
            WHEN LEN(hp_clean) NOT BETWEEN 10 AND 14                            THEN 1
            -- Digit subscriber sama semua (0812999999) atau berulang 2-digit (081212121212)
            WHEN SUBSTRING(hp_clean, 5, 1) = RIGHT(hp_clean, 1)
                 AND REPLACE(SUBSTRING(hp_clean, 5, 20), SUBSTRING(hp_clean, 5, 1), '') = ''
                                                                                THEN 1
            WHEN SUBSTRING(hp_clean, 5, 2) = RIGHT(hp_clean, 2)
                 AND REPLACE(SUBSTRING(hp_clean, 5, 20), SUBSTRING(hp_clean, 5, 2), '') = ''
                                                                                THEN 1
            ELSE 2
        END

    -- [LUAR NEGERI] Cek prefix mobile vs landline/kantor per negara utama HSBC:
    -- Singapura (+65): mobile 8/9 (8 digit), landline kantor 6/3 -> 1
    WHEN hp_clean LIKE '65%'  THEN CASE WHEN hp_clean LIKE '65[89]%'       AND LEN(hp_clean) = 10             THEN 2 ELSE 1 END
    -- Malaysia (+60): mobile 1x (11-12 digit), landline kantor 3/4/7/8x -> 1
    WHEN hp_clean LIKE '60%'  THEN CASE WHEN hp_clean LIKE '601[0-9]%'     AND LEN(hp_clean) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
    -- Hong Kong (+852): mobile 4/5/6/7/8/9 (11 digit), landline kantor 2/3 -> 1
    WHEN hp_clean LIKE '852%' THEN CASE WHEN hp_clean LIKE '852[456789]%'  AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
    -- Australia (+61): mobile 4 (11 digit), landline kantor 2/3/7/8 -> 1
    WHEN hp_clean LIKE '61%'  THEN CASE WHEN hp_clean LIKE '614%'          AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
    -- Inggris / UK (+44): mobile 7 (12 digit), landline kantor 1/2/3/8 -> 1
    WHEN hp_clean LIKE '44%'  THEN CASE WHEN hp_clean LIKE '447%'          AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    -- Jepang (+81): mobile 70/80/90 (12 digit), landline kantor 3/6/dll -> 1
    WHEN hp_clean LIKE '81%'  THEN CASE WHEN hp_clean LIKE '81[789]0%'     AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    -- Tiongkok (+86): mobile 13-19 (13 digit), landline kantor 10/21/20/755 -> 1
    WHEN hp_clean LIKE '86%'  THEN CASE WHEN hp_clean LIKE '861[3-9]%'     AND LEN(hp_clean) = 13             THEN 2 ELSE 1 END
    -- Taiwan (+886): mobile 9 (12 digit), landline kantor 2/4/7 -> 1
    WHEN hp_clean LIKE '886%' THEN CASE WHEN hp_clean LIKE '8869%'         AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    -- Korea Selatan (+82): mobile 10/11/16-19 (11-12 digit), landline kantor 2/3x/5x -> 1
    WHEN hp_clean LIKE '82%'  THEN CASE WHEN hp_clean LIKE '821[016789]%'  AND LEN(hp_clean) BETWEEN 11 AND 12 THEN 2 ELSE 1 END
    -- India (+91): mobile 6-9 (12 digit), landline kantor 11/22/80 -> 1
    WHEN hp_clean LIKE '91%'  THEN CASE WHEN hp_clean LIKE '91[6-9]%'      AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    -- Thailand (+66): mobile 6/8/9 (11 digit), landline kantor 2 -> 1
    WHEN hp_clean LIKE '66%'  THEN CASE WHEN hp_clean LIKE '66[689]%'      AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
    -- Filipina (+63): mobile 9 (12 digit), landline kantor 2 -> 1
    WHEN hp_clean LIKE '63%'  THEN CASE WHEN hp_clean LIKE '639%'          AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    -- UAE (+971) & Arab Saudi (+966): mobile 5 (12 digit), landline kantor -> 1
    WHEN hp_clean LIKE '971%' THEN CASE WHEN hp_clean LIKE '9715%'         AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    WHEN hp_clean LIKE '966%' THEN CASE WHEN hp_clean LIKE '9665%'         AND LEN(hp_clean) = 12             THEN 2 ELSE 1 END
    -- Jerman (+49), Prancis (+33), Belanda (+31):
    WHEN hp_clean LIKE '49%'  THEN CASE WHEN hp_clean LIKE '491[567]%'     AND LEN(hp_clean) BETWEEN 12 AND 13 THEN 2 ELSE 1 END
    WHEN hp_clean LIKE '33%'  THEN CASE WHEN hp_clean LIKE '33[67]%'       AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
    WHEN hp_clean LIKE '31%'  THEN CASE WHEN hp_clean LIKE '316%'          AND LEN(hp_clean) = 11             THEN 2 ELSE 1 END
    -- USA / Kanada (+1, 11 digit): tolak toll-free kantor (800/888/877/866/855/844/833) & label OFFICE/HOME
    WHEN hp_clean LIKE '1%' AND LEN(hp_clean) = 11 THEN
        CASE
            WHEN hp_clean LIKE '1800%' OR hp_clean LIKE '1888%' OR hp_clean LIKE '1877%'
                 OR hp_clean LIKE '1866%' OR hp_clean LIKE '1855%' OR hp_clean LIKE '1844%' OR hp_clean LIKE '1833%'
                 OR hp_clean NOT LIKE '1[2-9][0-9][0-9][2-9]%'
                 OR is_fixed_label = 1                                          THEN 1
            ELSE 2
        END
    -- Negara lainnya: wajib punya penanda internasional (+/00) agar telp lokal tanpa '0' (misal 2155512345) tidak lolos
    WHEN has_intl = 1 AND is_fixed_label = 0 AND LEN(hp_clean) BETWEEN 10 AND 15
                                                                                THEN 2
    ELSE 1
END;


-- 4. Agregasi level CIF (0 = NULL, 1 = INVALID, 2 = VALID; setidaknya punya 1 nomor HP valid -> MAX = 2)
SELECT
    cif,
    MAX(hp_flag) AS hp_flag
INTO #cif_hp
FROM #stage_hp
GROUP BY cif;

CREATE CLUSTERED INDEX IX_cif_hp ON #cif_hp(cif);
