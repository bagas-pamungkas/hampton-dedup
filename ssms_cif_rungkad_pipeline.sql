/* ============================================================================
   PIPELINE KLASIFIKASI CIF RUNGKAD (TERPISAH 1 PER 1: HP -> EMAIL -> ALAMAT -> GABUNG)
   ============================================================================
   - Strategi      : Cek 1 kolom per step (ringan & cepat seperti ssms_data_profiling_v2.sql),
                     simpan hasil per-CIF ke #temp terindeks, lalu gabung di akhir + balance.
   - Base CIF      : cif apa adanya dari dbo.NAMA_TABEL (tanpa diolah; best-status wins)
   - Flag per Field: 0 = NULL / KOSONG, 1 = INVALID, 2 = VALID (MAX per CIF = best-status wins; flag < 2 = RUNGKAD)
       * STEP 1 (HP)     : 0 = NULL/blank | 1 = all-zero, berulang, dummy, huruf/simbol/E+, < 5 digit (>= 5 digit OK) | 2 = VALID
       * STEP 2 (EMAIL)  : 0 = NULL/blank | 1 = all-zero, berulang, dummy (email.com & mail.com OK), format invalid, typo/disposable | 2 = VALID
       * STEP 3 (ALAMAT) : 0 = tidak ada di tabel alamat / CFNA2-5 kosong | 1 = tanpa huruf, dummy, < 10 char / 1 kata, tanpa jalan/perum/gedung/RT-RW, tanpa nomor/blok/RT-RW, PO BOX, zip fiktif, tanpa wilayah & zip | 2 = VALID (luar negeri default 2 — ubah ke THEN 1 jika mau invalid)
   - Balance Tier  : casatd_bal_idr (NULL -> 0; sudah total saving+ca+td+bond)
                     HIGH BALANCE >= 1 Miliar (1,000,000,000)
   - Keamanan      : Hanya pakai #temp di tempdb (otomatis hilang saat tab SSMS ditutup),
                     ZERO-PII, tanpa CROSS APPLY.

   CARA PAKAI DI SSMS:
   1. Tekan Ctrl + H (Find & Replace):
      - Ganti dbo.NAMA_TABEL         -> schema.tabel nasabah Anda (base CIF)
      - Ganti dbo.NAMA_TABEL_ALAMAT  -> schema.tabel alamat Anda (CFNA2-CFNA5)
      - Ganti dbo.NAMA_TABEL_BALANCE -> schema.tabel balance Anda
      - (Referensi wilayah: t1_rep.p_CFPAR2)
   2. Jalankan berurutan STEP 1 -> STEP 2 -> STEP 3 -> STEP 4 -> STEP 5 (atau F5 sekaligus).
   ============================================================================ */

SET NOCOUNT ON;


/* ============================================================================
   STEP 1: CEK HP SAJA (TERPISAH) -> #cif_hp (base semua CIF dari dbo.NAMA_TABEL)
   ============================================================================ */
DROP TABLE IF EXISTS #stage_hp;
DROP TABLE IF EXISTS #cif_hp;

SELECT
    cif,
    hp_trim,
    hp_s,
    REPLACE(hp_s, '+', '') AS hp_d,
    CASE
        WHEN hp_s LIKE '+628%' THEN '0' + SUBSTRING(hp_s, 4, 50)
        WHEN hp_s LIKE '628%'  THEN '0' + SUBSTRING(hp_s, 3, 50)
        WHEN hp_s LIKE '08%'   THEN hp_s
        ELSE ''
    END AS hp_norm
INTO #stage_hp
FROM (
    SELECT
        cif,
        LTRIM(RTRIM(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                  AS hp_trim,
        REPLACE(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13) + '-().', '       '), ' ', '') AS hp_s
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE cif IS NOT NULL
) t;

SELECT
    cif,
    -- 0 = NULL/BLANK, 1 = INVALID, 2 = VALID; MAX = best-status wins per CIF
    MAX(CASE
        WHEN hp_trim IS NULL OR hp_trim = ''                                THEN 0
        WHEN hp_d = ''
             OR (LEFT(hp_d, 1) = '0' AND hp_d NOT LIKE '%[^0]%')
             OR (LEN(hp_d) >= 2 AND LEFT(hp_d, 1) = RIGHT(hp_d, 1) AND REPLACE(hp_d, LEFT(hp_d, 1), '') = '')
             OR UPPER(hp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'NO HP', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
             OR (LEN(hp_trim) >= 2 AND LEFT(hp_trim, 1) = RIGHT(hp_trim, 1) AND REPLACE(hp_trim, LEFT(hp_trim, 1), '') = '')
             OR hp_trim LIKE '%[/,;]%'
             OR hp_trim LIKE '%[0-9][Ee][+-][0-9]%'
             OR hp_d LIKE '%[^0-9]%' OR CHARINDEX('+', hp_s, 2) > 0
             OR LEN(hp_d) < 5                                               THEN 1
        WHEN hp_norm <> '' AND LEN(hp_norm) >= 8
             AND (
                 (SUBSTRING(hp_norm, 5, 1) = RIGHT(hp_norm, 1) AND REPLACE(SUBSTRING(hp_norm, 5, 50), SUBSTRING(hp_norm, 5, 1), '') = '')
                 OR (SUBSTRING(hp_norm, 3, 2) = RIGHT(hp_norm, 2) AND REPLACE(SUBSTRING(hp_norm, 3, 50), SUBSTRING(hp_norm, 3, 2), '') = '')
                 OR hp_norm IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
             )                                                              THEN 1
        ELSE 2
    END) AS hp_flag
INTO #cif_hp
FROM #stage_hp
GROUP BY cif;

DROP TABLE IF EXISTS #stage_hp;
CREATE CLUSTERED INDEX IX_cif_hp ON #cif_hp(cif);


/* ============================================================================
   STEP 2: CEK EMAIL SAJA (TERPISAH) -> #cif_email
   ============================================================================ */
DROP TABLE IF EXISTS #stage_email;
DROP TABLE IF EXISTS #cif_email;

SELECT
    cif,
    e,
    LEFT(e, CASE WHEN at_pos > 1 THEN at_pos - 1 ELSE 0 END)            AS local_part,
    CASE WHEN at_pos > 0 THEN SUBSTRING(e, at_pos + 1, 100) ELSE '' END AS domain_part
INTO #stage_email
FROM (
    SELECT cif, e, CHARINDEX('@', e) AS at_pos
    FROM (
        SELECT
            cif,
            LOWER(LTRIM(RTRIM(TRANSLATE(email, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS e
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL
    ) t1
) t2;

SELECT
    cif,
    -- 0 = NULL/BLANK, 1 = INVALID, 2 = VALID; MAX = best-status wins per CIF
    MAX(CASE
        WHEN e IS NULL OR e = ''                                            THEN 0
        WHEN (LEFT(e, 1) = '0' AND e NOT LIKE '%[^0]%')
             OR (LEN(e) >= 2 AND LEFT(e, 1) = RIGHT(e, 1) AND REPLACE(e, LEFT(e, 1), '') = '')
             OR e IN ('-', '.', 'na', 'n/a', 'none', 'null', 'tidak ada', 'tidakada', 'noemail', 'no email', 'belum ada', 'belumada', 'kosong', 'xxx', 'test', 'dummy')
             OR local_part IN ('noemail', 'no_email', 'no-email', 'nomail', 'no_mail', 'tanpaemail', 'none', 'null', 'na', 'tidakada', 'tidak_ada', 'tidak-ada', 'belumada', 'belum_ada', 'belum-ada', 'kosong', 'test', 'testing', 'dummy', 'xxx', 'xxxx', '0000', '00000', 'abc', 'abcd', 'asdf', 'qwerty', '123', '1234', '12345', '123456', 'anonim')
             OR (LEN(local_part) = 1 AND CHARINDEX('.', domain_part) = 2)
             OR e LIKE '%[,;]%' OR CHARINDEX('@', domain_part) > 0 OR e LIKE '% %'
             OR local_part = '' OR domain_part = '' OR CHARINDEX('.', domain_part) = 0
             OR e LIKE '%[^a-z0-9._%+@-]%'
             OR LEFT(local_part, 1) = '.' OR RIGHT(local_part, 1) = '.' OR local_part LIKE '%..%'
             OR LEFT(domain_part, 1) IN ('.', '-') OR RIGHT(domain_part, 1) IN ('.', '-')
             OR domain_part LIKE '%..%' OR domain_part LIKE '%.-%' OR domain_part LIKE '%-.%'
             OR CHARINDEX('.', REVERSE(domain_part)) <= 2
             OR LEFT(REVERSE(domain_part), CASE WHEN CHARINDEX('.', REVERSE(domain_part)) > 1 THEN CHARINDEX('.', REVERSE(domain_part)) - 1 ELSE 0 END) LIKE '%[^a-z]%'
                                                                            THEN 1
        -- Fast-path domain valid mayoritas (termasuk email.com & mail.com)
        WHEN domain_part IN ('gmail.com', 'yahoo.com', 'yahoo.co.id', 'hotmail.com', 'outlook.com', 'icloud.com', 'ymail.com', 'live.com', 'email.com', 'mail.com')
                                                                            THEN 2
        WHEN domain_part IN (
                 'test.com', 'dummy.com', 'example.com', 'noemail.com', 'none.com', 'na.com',
                 'xxx.com', 'a.com', 'b.c', 'abc.com', 'xyz.com',
                 'co.id', 'or.id', 'ac.id', 'go.id', 'net.id', 'web.id', 'sch.id', 'biz.id', 'my.id', 'com.sg', 'co.uk',
                 'gamil.com', 'gmial.com', 'gmal.com', 'gmaill.com', 'gnail.com', 'gimail.com',
                 'gmail.con', 'gmail.co', 'gmail.cm', 'gmail.cmo', 'gmail.om', 'gmail.cim', 'gmail.id', 'gmail.co.id',
                 'yaho.com', 'yahooo.com', 'yhoo.com', 'yahho.com', 'yahoo.con', 'yahoo.co', 'yahoo.cm', 'yaho.co.id', 'yahoo.co.i',
                 'ymail.con', 'hotmial.com', 'hotmal.com', 'hotmail.con', 'hotmail.co',
                 'outlok.com', 'outlook.con', 'icloud.con', 'iclud.com',
                 'mailinator.com', 'yopmail.com', 'guerrillamail.com', '10minutemail.com',
                 'tempmail.com', 'temp-mail.org', 'throwaway.email', 'sharklasers.com',
                 'trashmail.com', 'dispostable.com', 'getnada.com', 'maildrop.cc'
             )                                                              THEN 1
        ELSE 2
    END) AS em_flag
INTO #cif_email
FROM #stage_email
GROUP BY cif;

DROP TABLE IF EXISTS #stage_email;
CREATE CLUSTERED INDEX IX_cif_email ON #cif_email(cif);


/* ============================================================================
   STEP 3: CEK ALAMAT (DIPECAH 3A -> 3B -> 3C -> 3D -> 3E -> 3F BIAR RINGAN) -> #cif_addr
   ============================================================================ */

-- STEP 3A: Tabel referensi wilayah dari t1_rep.p_CFPAR2 (< 1 detik)
DROP TABLE IF EXISTS #ref_zip;
DROP TABLE IF EXISTS #ref_region;

SELECT DISTINCT zip5
INTO #ref_zip
FROM (
    SELECT LTRIM(RTRIM(CAST(CP2ZIP AS VARCHAR(10)))) AS zip5
    FROM t1_rep.p_CFPAR2 WITH (NOLOCK)
) r
WHERE zip5 IS NOT NULL AND LEN(zip5) = 5 AND zip5 LIKE '[1-9][0-9][0-9][0-9][0-9]';

CREATE CLUSTERED INDEX IX_ref_zip ON #ref_zip(zip5);

WITH ref_reg AS (
    SELECT
        CASE
            WHEN LEFT(dt2_norm, 10) = 'KABUPATEN ' THEN LTRIM(SUBSTRING(dt2_norm, 11, 100))
            WHEN LEFT(dt2_norm, 5)  = 'KOTA '      THEN LTRIM(SUBSTRING(dt2_norm, 6, 100))
            WHEN LEFT(dt2_norm, 5)  = 'KAB. '      THEN LTRIM(SUBSTRING(dt2_norm, 6, 100))
            WHEN LEFT(dt2_norm, 4)  = 'KAB '       THEN LTRIM(SUBSTRING(dt2_norm, 5, 100))
            ELSE dt2_norm
        END AS dt2_core,
        prv_norm AS ref_prv
    FROM (
        SELECT
            LTRIM(RTRIM(REPLACE(REPLACE(UPPER(COALESCE(CP2DT2, '')), ', WIL.KOTA', ''), ', WIL. KOTA', ''))) AS dt2_norm,
            UPPER(LTRIM(RTRIM(COALESCE(CP2PRV, '')))) AS prv_norm
        FROM t1_rep.p_CFPAR2 WITH (NOLOCK)
    ) r
)
SELECT reg_name
INTO #ref_region
FROM (
    SELECT DISTINCT dt2_core AS reg_name FROM ref_reg WHERE dt2_core <> ''
    UNION
    SELECT DISTINCT ref_prv  AS reg_name FROM ref_reg WHERE ref_prv  <> ''
) u;

CREATE CLUSTERED INDEX IX_ref_region ON #ref_region(reg_name);


-- STEP 3B: Baca tabel alamat (hanya CIF di base table) & rapikan CFNA2-5 -> #addr_raw
DROP TABLE IF EXISTS #addr_raw;

SELECT
    raw_tbl.cif,
    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA2, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c2,
    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA3, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c3,
    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA4, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c4,
    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA5, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c5
INTO #addr_raw
FROM dbo.NAMA_TABEL_ALAMAT raw_tbl WITH (NOLOCK)
INNER JOIN #cif_hp base_c ON base_c.cif = raw_tbl.cif;


-- STEP 3C: Gabung CFNA2-5 & normalisasi tanda baca/spasi (1x materialisasi) -> #addr_norm
DROP TABLE IF EXISTS #addr_norm;

SELECT
    cif,
    full_addr,
    ' ' + LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(TRANSLATE(full_addr, ',./-();:', '        '), '  ', ' '), '  ', ' '), '  ', ' '))) + ' ' AS addr_sp
INTO #addr_norm
FROM (
    SELECT
        cif,
        CASE
            WHEN c5 <> '' AND (
                (c2 <> '' AND CHARINDEX(LEFT(REPLACE(c2, ' ', ''), 10), REPLACE(c5, ' ', '')) > 0)
                OR (c2 = '' AND c3 <> '' AND CHARINDEX(LEFT(REPLACE(c3, ' ', ''), 10), REPLACE(c5, ' ', '')) > 0)
            ) THEN c5
            ELSE CONCAT_WS(' ', NULLIF(c2, ''), NULLIF(c3, ''), NULLIF(c4, ''), NULLIF(c5, ''))
        END AS full_addr
    FROM #addr_raw
) f;

DROP TABLE IF EXISTS #addr_raw;


-- STEP 3D: Cek struktur dasar (1x flat scan tanpa JOIN, tanpa nested inlining) -> #addr_base
DROP TABLE IF EXISTS #addr_base;

SELECT
    cif,
    full_addr,
    addr_sp,
    -- 0 = kosong, 1 = invalid, 2 = valid (luar negeri), 9 = lolos struktur (lanjut cek zip/region di 3E-3F)
    CASE
        WHEN full_addr = ''                                                 THEN 0
        WHEN full_addr NOT LIKE '%[A-Z]%'
             OR full_addr IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'UNKNOWN', 'TIDAK ADA', 'TIDAK DIKETAHUI', 'BELUM ADA', 'KOSONG', 'SDA', 'SAMA', 'SAMA DENGAN KTP', 'TEST', 'TESTING', 'TEST ALAMAT', 'DUMMY', 'XXX', 'XXXX', 'INDONESIA')
             OR (LEN(full_addr) >= 2 AND LEFT(full_addr, 1) = RIGHT(full_addr, 1) AND REPLACE(full_addr, LEFT(full_addr, 1), '') = '')
             OR addr_sp LIKE '% SAMA DENGAN KTP %' OR addr_sp LIKE '% SESUAI KTP %' OR addr_sp LIKE '% TIDAK ADA ALAMAT %'
             OR LEN(full_addr) < 10 OR CHARINDEX(' ', full_addr) = 0
             OR addr_sp LIKE '% PO BOX %' OR addr_sp LIKE '% POBOX %' OR addr_sp LIKE '% KOTAK POS %'
                                                                            THEN 1
        WHEN (
                 addr_sp LIKE '% JL %' OR addr_sp LIKE '% JLN %' OR addr_sp LIKE '% JALAN %'
                 OR addr_sp LIKE '% GG %' OR addr_sp LIKE '% GANG %' OR addr_sp LIKE '% LORONG %' OR addr_sp LIKE '% LRG %'
                 OR addr_sp LIKE '% PERUM %' OR addr_sp LIKE '% PERUMAHAN %' OR addr_sp LIKE '% KOMP %' OR addr_sp LIKE '% KOMPLEK %' OR addr_sp LIKE '% KOMPLEKS %'
                 OR addr_sp LIKE '% CLUSTER %' OR addr_sp LIKE '% RESIDENCE %' OR addr_sp LIKE '% TAMAN %' OR addr_sp LIKE '% BUKIT %'
                 OR addr_sp LIKE '% VILLA %' OR addr_sp LIKE '% VILA %' OR addr_sp LIKE '% GRAHA %' OR addr_sp LIKE '% GRIYA %'
                 OR addr_sp LIKE '% PURI %' OR addr_sp LIKE '% BUMI %' OR addr_sp LIKE '% REGENCY %' OR addr_sp LIKE '% GARDEN %' OR addr_sp LIKE '% PARK %'
                 OR addr_sp LIKE '% KP %' OR addr_sp LIKE '% KMP %' OR addr_sp LIKE '% KAMPUNG %' OR addr_sp LIKE '% DUSUN %' OR addr_sp LIKE '% DSN %' OR addr_sp LIKE '% BANJAR %'
                 OR addr_sp LIKE '% APT %' OR addr_sp LIKE '% APARTEMEN %' OR addr_sp LIKE '% APARTEMENT %' OR addr_sp LIKE '% TOWER %' OR addr_sp LIKE '% TWR %'
                 OR addr_sp LIKE '% GEDUNG %' OR addr_sp LIKE '% GDG %' OR addr_sp LIKE '% MENARA %' OR addr_sp LIKE '% PLAZA %' OR addr_sp LIKE '% WISMA %'
                 OR addr_sp LIKE '% RUKO %' OR addr_sp LIKE '% RUKAN %' OR addr_sp LIKE '% LT %' OR addr_sp LIKE '% LANTAI %' OR addr_sp LIKE '% FLOOR %'
                 OR addr_sp LIKE '% SUITE %' OR addr_sp LIKE '% UNIT %' OR addr_sp LIKE '% KANTOR %' OR addr_sp LIKE '% OFFICE %'
                 OR addr_sp LIKE '% NO %' OR addr_sp LIKE '% NOMOR %' OR addr_sp LIKE '% BLOK %' OR addr_sp LIKE '% BLK %' OR addr_sp LIKE '% KAV %' OR addr_sp LIKE '% KAVLING %'
                 OR addr_sp LIKE '% RT %' OR addr_sp LIKE '% RW %'
                 OR full_addr LIKE '%RT[0-9]%' OR full_addr LIKE '%RW[0-9]%' OR full_addr LIKE '%NO[0-9]%' OR full_addr LIKE '%[0-9][0-9]/[0-9][0-9]%'
             )
             AND (
                 addr_sp LIKE '% NO [0-9]%' OR addr_sp LIKE '% NO [A-Z][0-9]%'
                 OR addr_sp LIKE '% BLOK [A-Z0-9]%' OR addr_sp LIKE '% BLK [A-Z0-9]%' OR addr_sp LIKE '% KAV [A-Z0-9]%'
                 OR addr_sp LIKE '% RT [0-9]%' OR addr_sp LIKE '% RW [0-9]%'
                 OR addr_sp LIKE '% LT [0-9]%' OR addr_sp LIKE '% LANTAI [0-9]%' OR addr_sp LIKE '% UNIT [A-Z0-9]%' OR addr_sp LIKE '% SUITE [A-Z0-9]%'
                 OR full_addr LIKE '%RT[0-9]%' OR full_addr LIKE '%NO[0-9]%' OR full_addr LIKE '%[0-9]/[0-9]%'
                 OR addr_sp LIKE '% [0-9] %' OR addr_sp LIKE '% [0-9][0-9] %' OR addr_sp LIKE '% [0-9][0-9][0-9] %'
                 OR addr_sp LIKE '% [A-Z][0-9] %' OR addr_sp LIKE '% [A-Z][0-9][0-9] %'
             )                                                              THEN 9
        -- Alamat luar negeri: default 2 (ubah ke THEN 1 jika mau dianggap invalid untuk Welcome Pack domestik)
        WHEN addr_sp LIKE '% SINGAPORE %' OR addr_sp LIKE '% MALAYSIA %' OR addr_sp LIKE '% AUSTRALIA %'
             OR addr_sp LIKE '% JAPAN %' OR addr_sp LIKE '% HONG KONG %' OR addr_sp LIKE '% HONGKONG %'
             OR addr_sp LIKE '% UNITED STATES %' OR addr_sp LIKE '% USA %' OR addr_sp LIKE '% UNITED KINGDOM %'
             OR addr_sp LIKE '% SYDNEY %' OR addr_sp LIKE '% MELBOURNE %' OR addr_sp LIKE '% TOKYO %'
             OR addr_sp LIKE '% KUALA LUMPUR %' OR addr_sp LIKE '% LONDON %' OR addr_sp LIKE '% TAIWAN %'
                                                                            THEN 2
        ELSE 1
    END AS base_flag
INTO #addr_base
FROM #addr_norm;

DROP TABLE IF EXISTS #addr_norm;


-- STEP 3E: Ekstrak zip_cand & 1-2 kata terakhir (HANYA baris lolos struktur: base_flag = 9) -> #addr_key
DROP TABLE IF EXISTS #addr_key;

SELECT
    cif,
    full_addr,
    addr_sp,
    CASE WHEN zip_pos > 0 THEN REVERSE(SUBSTRING(rev_sp, zip_pos + 1, 5)) ELSE '' END AS zip_cand,
    CASE WHEN sp1 > 2     THEN REVERSE(SUBSTRING(rev_sp, 2, sp1 - 2))     ELSE '' END AS last_1w,
    CASE WHEN sp2 > 2     THEN REVERSE(SUBSTRING(rev_sp, 2, sp2 - 2))     ELSE '' END AS last_2w
INTO #addr_key
FROM (
    SELECT
        cif,
        full_addr,
        addr_sp,
        rev_sp,
        PATINDEX('% [0-9][0-9][0-9][0-9][1-9] %', rev_sp) AS zip_pos,
        CHARINDEX(' ', rev_sp, 2)                          AS sp1,
        CASE WHEN CHARINDEX(' ', rev_sp, 2) > 1
             THEN CHARINDEX(' ', rev_sp, CHARINDEX(' ', rev_sp, 2) + 1)
             ELSE 0 END                                    AS sp2
    FROM (
        SELECT cif, full_addr, addr_sp, REVERSE(addr_sp) AS rev_sp
        FROM #addr_base
        WHERE base_flag = 9
    ) r
) p;


-- STEP 3F: Cocokkan kode pos & wilayah ke #ref_zip/#ref_region + agregasi per CIF -> #cif_addr
DROP TABLE IF EXISTS #cif_addr;

SELECT
    cif,
    -- 0 = NULL/KOSONG, 1 = INVALID, 2 = VALID; MAX = best-status wins per CIF
    MAX(addr_flag) AS addr_flag
INTO #cif_addr
FROM (
    SELECT cif, base_flag AS addr_flag
    FROM #addr_base
    WHERE base_flag IN (0, 1, 2)

    UNION ALL

    SELECT
        k.cif,
        CASE
            WHEN k.zip_cand <> '' AND z.zip5 IS NOT NULL                            THEN 2
            WHEN k.zip_cand = '' AND (r1.reg_name IS NOT NULL OR r2.reg_name IS NOT NULL)
                                                                                    THEN 2
            WHEN k.zip_cand = '' AND (
                     k.addr_sp LIKE '% KEL %' OR k.addr_sp LIKE '% KELURAHAN %' OR k.addr_sp LIKE '% DESA %' OR k.addr_sp LIKE '% DS %'
                     OR k.addr_sp LIKE '% KEC %' OR k.addr_sp LIKE '% KECAMATAN %' OR k.addr_sp LIKE '% KCMTN %'
                     OR k.addr_sp LIKE '% KL %' OR k.addr_sp LIKE '% KC %' OR k.addr_sp LIKE '% KAB %' OR k.addr_sp LIKE '% KABUPATEN %' OR k.addr_sp LIKE '% KOTA %'
                     OR k.full_addr LIKE '%KELURAHAN%' OR k.full_addr LIKE '%KECAMATAN%' OR k.full_addr LIKE '%KEL.%' OR k.full_addr LIKE '%KEC.%'
                     OR k.addr_sp LIKE '% JAKARTA %' OR k.addr_sp LIKE '% JKT %' OR k.addr_sp LIKE '% JAKSEL %' OR k.addr_sp LIKE '% JAKPUS %' OR k.addr_sp LIKE '% JAKBAR %' OR k.addr_sp LIKE '% JAKTIM %' OR k.addr_sp LIKE '% JAKUT %'
                     OR k.addr_sp LIKE '% TANGSEL %' OR k.addr_sp LIKE '% JOGJA %' OR k.addr_sp LIKE '% SOLO %'
                     OR k.addr_sp LIKE '% JABAR %' OR k.addr_sp LIKE '% JATENG %' OR k.addr_sp LIKE '% JATIM %'
                 )                                                                  THEN 2
            -- Fallback alamat luar negeri untuk baris yg lolos struktur tapi zip/kota bukan Indonesia (ubah ke THEN 1 jika mau invalid)
            WHEN k.addr_sp LIKE '% SINGAPORE %' OR k.addr_sp LIKE '% MALAYSIA %' OR k.addr_sp LIKE '% AUSTRALIA %'
                 OR k.addr_sp LIKE '% JAPAN %' OR k.addr_sp LIKE '% HONG KONG %' OR k.addr_sp LIKE '% HONGKONG %'
                 OR k.addr_sp LIKE '% UNITED STATES %' OR k.addr_sp LIKE '% USA %' OR k.addr_sp LIKE '% UNITED KINGDOM %'
                 OR k.addr_sp LIKE '% SYDNEY %' OR k.addr_sp LIKE '% MELBOURNE %' OR k.addr_sp LIKE '% TOKYO %'
                 OR k.addr_sp LIKE '% KUALA LUMPUR %' OR k.addr_sp LIKE '% LONDON %' OR k.addr_sp LIKE '% TAIWAN %'
                                                                                    THEN 2
            ELSE 1
        END AS addr_flag
    FROM #addr_key k
    LEFT JOIN #ref_zip z     ON z.zip5      = k.zip_cand
    LEFT JOIN #ref_region r1 ON r1.reg_name = k.last_1w
    LEFT JOIN #ref_region r2 ON r2.reg_name = k.last_2w
) u
GROUP BY cif;

DROP TABLE IF EXISTS #addr_base;
DROP TABLE IF EXISTS #addr_key;
CREATE CLUSTERED INDEX IX_cif_addr ON #cif_addr(cif);


/* ============================================================================
   STEP 4: GABUNGKAN HP + EMAIL + ALAMAT + BALANCE -> #cif_final
   ============================================================================ */
DROP TABLE IF EXISTS #cif_final;

SELECT
    h.cif,
    h.hp_flag,
    COALESCE(e.em_flag, 0)   AS em_flag,
    COALESCE(a.addr_flag, 0) AS addr_flag,
    CASE WHEN h.hp_flag = 2 AND COALESCE(e.em_flag, 0) = 2 AND COALESCE(a.addr_flag, 0) = 2 THEN 0 ELSE 1 END AS is_rungkad,
    (CASE WHEN h.hp_flag < 2 THEN 1 ELSE 0 END)
        + (CASE WHEN COALESCE(e.em_flag, 0) < 2 THEN 1 ELSE 0 END)
        + (CASE WHEN COALESCE(a.addr_flag, 0) < 2 THEN 1 ELSE 0 END) AS fail_count,
    COALESCE(NULLIF(CONCAT_WS(' + ',
        CASE WHEN h.hp_flag < 2 THEN 'HP' END,
        CASE WHEN COALESCE(e.em_flag, 0) < 2 THEN 'EMAIL' END,
        CASE WHEN COALESCE(a.addr_flag, 0) < 2 THEN 'ALAMAT' END
    ), ''), 'CLEAN') AS failure_combo,
    CASE
        WHEN COALESCE(b.casatd_bal_idr, 0) >= 1000000000 THEN '4. HIGH (>= 1 M)'
        WHEN COALESCE(b.casatd_bal_idr, 0) >  100000000  THEN '3. AFFLUENT (> 100 Jt - 1 M)'
        WHEN COALESCE(b.casatd_bal_idr, 0) >  10000000   THEN '2. MID (> 10 Jt - 100 Jt)'
        WHEN COALESCE(b.casatd_bal_idr, 0) >  0          THEN '1. LOW (> 0 - 10 Jt)'
        WHEN COALESCE(b.casatd_bal_idr, 0) =  0          THEN '0. ZERO (= 0)'
        ELSE                                                  '-1. NEGATIF (< 0)'
    END AS balance_tier,
    -- shortcut: diasumsikan 1 CIF = 1 baris di tabel balance; casatd_bal_idr = total balance
    CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
    CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
    CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
    CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
    CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
INTO #cif_final
FROM #cif_hp h
LEFT JOIN #cif_email e             ON e.cif = h.cif
LEFT JOIN #cif_addr a              ON a.cif = h.cif
LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = h.cif;


/* ============================================================================
   STEP 5: 4 TABEL OUTPUT RINGKAS (< 1 DETIK DARI #cif_final — 100% ZERO-PII)
   ============================================================================ */

-- RESULT 0: HEADLINE — TOTAL CIF vs VALID vs RUNGKAD + TOTAL BALANCE
SELECT
    CASE
        WHEN GROUPING(is_rungkad) = 1 THEN '0. TOTAL SEMUA CIF'
        WHEN is_rungkad = 0           THEN '1. VALID / CLEAN (HP, EMAIL, ALAMAT OK)'
        ELSE                               '2. RUNGKAD / TIDAK VALID (MIN. 1 FIELD KENA)'
    END AS kategori,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(MAX(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0,
    SUM(CASE WHEN total_bal >= 1000000000 THEN 1 ELSE 0 END)                            AS cif_high_ge_1m,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(MAX(CASE WHEN GROUPING(is_rungkad) = 1 THEN SUM(total_bal) END) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM #cif_final
GROUP BY ROLLUP(is_rungkad)
ORDER BY GROUPING(is_rungkad) DESC, is_rungkad;


-- RESULT 1: BREAKDOWN BALANCE KHUSUS CIF RUNGKAD (yang tidak valid balancenya berapa aja)
WITH tot AS (
    SELECT COUNT(*) AS grand_cif, SUM(total_bal) AS grand_bal FROM #cif_final
)
SELECT
    CASE WHEN GROUPING(f.balance_tier) = 1 THEN '9. TOTAL CIF RUNGKAD' ELSE f.balance_tier END AS balance_tier,
    COUNT(*)                                                                            AS jumlah_cif_rungkad,
    CAST(100.0 * COUNT(*) / NULLIF(MAX(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_dari_cif_rungkad,
    CAST(100.0 * COUNT(*) / NULLIF(MAX(t.grand_cif), 0) AS DECIMAL(6, 2))               AS pct_dari_semua_cif,
    SUM(CASE WHEN f.hp_flag = 0 THEN 1 ELSE 0 END)                                      AS hp_null,
    SUM(CASE WHEN f.hp_flag = 1 THEN 1 ELSE 0 END)                                      AS hp_invalid,
    SUM(CASE WHEN f.em_flag = 0 THEN 1 ELSE 0 END)                                      AS email_null,
    SUM(CASE WHEN f.em_flag = 1 THEN 1 ELSE 0 END)                                      AS email_invalid,
    SUM(CASE WHEN f.addr_flag = 0 THEN 1 ELSE 0 END)                                    AS alamat_null,
    SUM(CASE WHEN f.addr_flag = 1 THEN 1 ELSE 0 END)                                    AS alamat_invalid,
    SUM(f.saving_bal)                                                                   AS total_saving_idr,
    SUM(f.ca_bal)                                                                       AS total_ca_idr,
    SUM(f.td_bal)                                                                       AS total_td_idr,
    SUM(f.bond_bal)                                                                     AS total_bond_idr,
    SUM(f.total_bal)                                                                    AS total_casatd_idr,
    CAST(100.0 * SUM(f.total_bal) / NULLIF(MAX(CASE WHEN GROUPING(f.balance_tier) = 1 THEN SUM(f.total_bal) END) OVER (), 0) AS DECIMAL(6, 2)) AS pct_dari_bal_rungkad,
    CAST(100.0 * SUM(f.total_bal) / NULLIF(MAX(t.grand_bal), 0) AS DECIMAL(6, 2))       AS pct_dari_semua_bal
FROM #cif_final f
CROSS JOIN tot t
WHERE f.is_rungkad = 1
GROUP BY ROLLUP(f.balance_tier)
ORDER BY GROUPING(f.balance_tier), f.balance_tier DESC;


-- RESULT 2: SUMMARY SEMUA CIF PER BALANCE TIER (Highlight populasi HIGH >= 1 M)
SELECT
    CASE WHEN GROUPING(balance_tier) = 1 THEN '9. TOTAL SEMUA CIF' ELSE balance_tier END AS balance_tier,
    COUNT(*)                                                                            AS total_cif,
    CAST(100.0 * COUNT(*) / NULLIF(MAX(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN is_rungkad = 0 THEN 1 ELSE 0 END)                                     AS cif_clean,
    SUM(CASE WHEN is_rungkad = 1 THEN 1 ELSE 0 END)                                     AS cif_rungkad,
    CAST(100.0 * SUM(CASE WHEN is_rungkad = 1 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_rungkad_dlm_tier,
    SUM(CASE WHEN hp_flag = 0 THEN 1 ELSE 0 END)                                        AS hp_null,
    SUM(CASE WHEN hp_flag = 1 THEN 1 ELSE 0 END)                                        AS hp_invalid,
    SUM(CASE WHEN em_flag = 0 THEN 1 ELSE 0 END)                                        AS email_null,
    SUM(CASE WHEN em_flag = 1 THEN 1 ELSE 0 END)                                        AS email_invalid,
    SUM(CASE WHEN addr_flag = 0 THEN 1 ELSE 0 END)                                      AS alamat_null,
    SUM(CASE WHEN addr_flag = 1 THEN 1 ELSE 0 END)                                      AS alamat_invalid,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    SUM(CASE WHEN is_rungkad = 1 THEN total_bal ELSE 0 END)                             AS casatd_rungkad_idr,
    CAST(100.0 * SUM(CASE WHEN is_rungkad = 1 THEN total_bal ELSE 0 END) / NULLIF(SUM(total_bal), 0) AS DECIMAL(6, 2)) AS pct_casatd_rungkad_dlm_tier
FROM #cif_final
GROUP BY ROLLUP(balance_tier)
ORDER BY GROUPING(balance_tier), balance_tier DESC;


-- RESULT 3: BREAKDOWN 8 KOMBINASI RUNGKAD (failure_combo) + HIGHLIGHT HIGH BALANCE
SELECT
    CASE WHEN GROUPING(failure_combo) = 1 THEN 'TOTAL SEMUA CIF' ELSE failure_combo END AS failure_combo,
    CASE WHEN GROUPING(failure_combo) = 1 THEN NULL ELSE MIN(fail_count) END            AS fail_count,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(MAX(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0,
    SUM(CASE WHEN total_bal > 0 AND total_bal <= 100000000 THEN 1 ELSE 0 END)           AS cif_low_mid,
    SUM(CASE WHEN total_bal > 100000000 AND total_bal < 1000000000 THEN 1 ELSE 0 END)   AS cif_affluent_100jt_1m,
    SUM(CASE WHEN total_bal >= 1000000000 THEN 1 ELSE 0 END)                            AS cif_high_ge_1m,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(MAX(CASE WHEN GROUPING(failure_combo) = 1 THEN SUM(total_bal) END) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM #cif_final
GROUP BY ROLLUP(failure_combo)
ORDER BY GROUPING(failure_combo), MIN(fail_count), jumlah_cif DESC;
