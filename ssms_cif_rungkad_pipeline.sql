/* ============================================================================
   PIPELINE KLASIFIKASI CIF RUNGKAD (TERPISAH 1 PER 1: HP -> EMAIL -> ALAMAT -> GABUNG)
   ============================================================================
   - Strategi      : Cek 1 kolom per step (ringan & cepat seperti ssms_data_profiling_v2.sql),
                     simpan hasil per-CIF ke #temp terindeks, lalu gabung di akhir + balance.
   - Base CIF      : cif apa adanya dari dbo.NAMA_TABEL (tanpa diolah; best-status wins)
   - Kriteria Rungkad (NULL & INVALID = RUNGKAD):
       * STEP 1 (HP)     : NULL/blank, all-zero, berulang, dummy, huruf/simbol/E+, < 5 digit
                           (>= 5 digit termasuk terlalu panjang dibiarkan OK)
       * STEP 2 (EMAIL)  : NULL/blank, all-zero, berulang, dummy (email.com & mail.com OK),
                           format tidak valid, typo domain populer / disposable
       * STEP 3 (ALAMAT) : tidak ada di tabel alamat / CFNA2-5 kosong, tanpa huruf, dummy,
                           < 10 char / 1 kata ("DEPOK"), tanpa jalan/perum/gedung/RT-RW
                           ("PANGKALAN JATI, CINERE"), tanpa nomor/blok/RT-RW, PO BOX,
                           kode pos 5 digit fiktif (tidak di p_CFPAR2), atau tanpa wilayah & zip
                           (alamat luar negeri default OK — ubah ke THEN 0 jika mau ikut rungkad)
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
    -- 1 = OK, 0 = RUNGKAD; MAX = best-status wins per CIF
    MAX(CASE
        WHEN hp_trim IS NULL OR hp_trim = '' OR hp_d = ''                   THEN 0
        WHEN (LEFT(hp_d, 1) = '0' AND hp_d NOT LIKE '%[^0]%')
             OR (LEN(hp_d) >= 2 AND LEFT(hp_d, 1) = RIGHT(hp_d, 1) AND REPLACE(hp_d, LEFT(hp_d, 1), '') = '')
             OR UPPER(hp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'NO HP', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
             OR (LEN(hp_trim) >= 2 AND LEFT(hp_trim, 1) = RIGHT(hp_trim, 1) AND REPLACE(hp_trim, LEFT(hp_trim, 1), '') = '')
             OR hp_trim LIKE '%[/,;]%'
             OR hp_trim LIKE '%[0-9][Ee][+-][0-9]%'
             OR hp_d LIKE '%[^0-9]%' OR CHARINDEX('+', hp_s, 2) > 0
             OR LEN(hp_d) < 5                                               THEN 0
        WHEN hp_norm <> '' AND LEN(hp_norm) >= 8
             AND (
                 (SUBSTRING(hp_norm, 5, 1) = RIGHT(hp_norm, 1) AND REPLACE(SUBSTRING(hp_norm, 5, 50), SUBSTRING(hp_norm, 5, 1), '') = '')
                 OR (SUBSTRING(hp_norm, 3, 2) = RIGHT(hp_norm, 2) AND REPLACE(SUBSTRING(hp_norm, 3, 50), SUBSTRING(hp_norm, 3, 2), '') = '')
                 OR hp_norm IN ('0812345678', '08123456789', '081234567890', '081234567891', '081234567899', '080123456789', '08987654321', '089876543210')
             )                                                              THEN 0
        ELSE 1
    END) AS hp_ok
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
    -- 1 = OK, 0 = RUNGKAD; MAX = best-status wins per CIF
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
                                                                            THEN 0
        -- Fast-path domain valid mayoritas (termasuk email.com & mail.com)
        WHEN domain_part IN ('gmail.com', 'yahoo.com', 'yahoo.co.id', 'hotmail.com', 'outlook.com', 'icloud.com', 'ymail.com', 'live.com', 'email.com', 'mail.com')
                                                                            THEN 1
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
             )                                                              THEN 0
        ELSE 1
    END) AS em_ok
INTO #cif_email
FROM #stage_email
GROUP BY cif;

DROP TABLE IF EXISTS #stage_email;
CREATE CLUSTERED INDEX IX_cif_email ON #cif_email(cif);


/* ============================================================================
   STEP 3: CEK ALAMAT SAJA (TERPISAH + t1_rep.p_CFPAR2) -> #cif_addr
   ============================================================================ */
DROP TABLE IF EXISTS #ref_zip;
DROP TABLE IF EXISTS #ref_region;
DROP TABLE IF EXISTS #stage_addr;
DROP TABLE IF EXISTS #cif_addr;

WITH ref_raw AS (
    SELECT
        LTRIM(RTRIM(CAST(CP2ZIP AS VARCHAR(10)))) AS zip5,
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
            CP2ZIP,
            LTRIM(RTRIM(REPLACE(REPLACE(UPPER(COALESCE(CP2DT2, '')), ', WIL.KOTA', ''), ', WIL. KOTA', ''))) AS dt2_norm,
            UPPER(LTRIM(RTRIM(COALESCE(CP2PRV, '')))) AS prv_norm
        FROM t1_rep.p_CFPAR2 WITH (NOLOCK)
    ) r
)
SELECT DISTINCT zip5
INTO #ref_zip
FROM ref_raw
WHERE zip5 IS NOT NULL AND LEN(zip5) = 5 AND zip5 LIKE '[1-9][0-9][0-9][0-9][0-9]';

CREATE CLUSTERED INDEX IX_ref_zip ON #ref_zip(zip5);

WITH ref_raw AS (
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
    SELECT DISTINCT dt2_core AS reg_name FROM ref_raw WHERE dt2_core <> ''
    UNION
    SELECT DISTINCT ref_prv  AS reg_name FROM ref_raw WHERE ref_prv  <> ''
) u;

CREATE CLUSTERED INDEX IX_ref_region ON #ref_region(reg_name);

SELECT
    a.cif,
    a.full_addr,
    a.addr_sp,
    CASE WHEN CHARINDEX(' ', a.rev_trim) > 1
         THEN REVERSE(LEFT(a.rev_trim, CASE WHEN CHARINDEX(' ', a.rev_trim) > 1 THEN CHARINDEX(' ', a.rev_trim) - 1 ELSE 0 END))
         ELSE a.addr_trim_sp END AS last_1w,
    CASE WHEN CHARINDEX(' ', a.rev_trim) > 1 AND CHARINDEX(' ', a.rev_trim, CHARINDEX(' ', a.rev_trim) + 1) > 1
         THEN REVERSE(LEFT(a.rev_trim, CASE WHEN CHARINDEX(' ', a.rev_trim, CHARINDEX(' ', a.rev_trim) + 1) > 1 THEN CHARINDEX(' ', a.rev_trim, CHARINDEX(' ', a.rev_trim) + 1) - 1 ELSE 0 END))
         ELSE a.addr_trim_sp END AS last_2w,
    CASE WHEN PATINDEX('% [0-9][0-9][0-9][0-9][1-9] %', REVERSE(a.addr_sp)) > 0
              AND a.addr_sp NOT LIKE '% PO BOX [1-9][0-9][0-9][0-9][0-9] %'
         THEN REVERSE(SUBSTRING(REVERSE(a.addr_sp), PATINDEX('% [0-9][0-9][0-9][0-9][1-9] %', REVERSE(a.addr_sp)) + 1, 5))
         ELSE '' END AS zip_cand
INTO #stage_addr
FROM (
    SELECT
        cif, full_addr, ' ' + addr_trim_sp + ' ' AS addr_sp, addr_trim_sp, REVERSE(addr_trim_sp) AS rev_trim
    FROM (
        SELECT
            cif, full_addr,
            LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(TRANSLATE(full_addr, ',./-();:', '        '), '  ', ' '), '  ', ' '), '  ', ' '))) AS addr_trim_sp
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
            FROM (
                SELECT
                    raw_tbl.cif,
                    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA2, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c2,
                    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA3, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c3,
                    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA4, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c4,
                    UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(raw_tbl.CFNA5, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c5
                FROM dbo.NAMA_TABEL_ALAMAT raw_tbl WITH (NOLOCK)
                INNER JOIN #cif_hp base_c ON base_c.cif = raw_tbl.cif -- hanya proses CIF yang ada di base table
            ) raw_a
        ) rebuilt
    ) norm_sp
) a;

SELECT
    a.cif,
    MAX(CASE
        WHEN a.full_addr = '' OR a.full_addr NOT LIKE '%[A-Z]%'             THEN 0
        WHEN a.full_addr IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'UNKNOWN', 'TIDAK ADA', 'TIDAK DIKETAHUI', 'BELUM ADA', 'KOSONG', 'SDA', 'SAMA', 'SAMA DENGAN KTP', 'TEST', 'TESTING', 'TEST ALAMAT', 'DUMMY', 'XXX', 'XXXX', 'INDONESIA')
             OR (LEN(a.full_addr) >= 2 AND LEFT(a.full_addr, 1) = RIGHT(a.full_addr, 1) AND REPLACE(a.full_addr, LEFT(a.full_addr, 1), '') = '')
             OR a.addr_sp LIKE '% SAMA DENGAN KTP %' OR a.addr_sp LIKE '% SESUAI KTP %' OR a.addr_sp LIKE '% TIDAK ADA ALAMAT %'
             OR LEN(a.full_addr) < 10 OR CHARINDEX(' ', a.full_addr) = 0
             OR a.addr_sp LIKE '% PO BOX %' OR a.addr_sp LIKE '% POBOX %' OR a.addr_sp LIKE '% KOTAK POS %'
                                                                            THEN 0
        -- Alamat luar negeri: default OK (ubah ke THEN 0 jika mau dianggap rungkad untuk Welcome Pack domestik)
        WHEN a.addr_sp LIKE '% SINGAPORE %' OR a.addr_sp LIKE '% MALAYSIA %' OR a.addr_sp LIKE '% AUSTRALIA %'
             OR a.addr_sp LIKE '% JAPAN %' OR a.addr_sp LIKE '% HONG KONG %' OR a.addr_sp LIKE '% HONGKONG %'
             OR a.addr_sp LIKE '% UNITED STATES %' OR a.addr_sp LIKE '% USA %' OR a.addr_sp LIKE '% UNITED KINGDOM %'
             OR a.addr_sp LIKE '% SYDNEY %' OR a.addr_sp LIKE '% MELBOURNE %' OR a.addr_sp LIKE '% TOKYO %'
             OR a.addr_sp LIKE '% KUALA LUMPUR %' OR a.addr_sp LIKE '% LONDON %' OR a.addr_sp LIKE '% TAIWAN %'
                                                                            THEN 1
        WHEN NOT (
                 a.addr_sp LIKE '% JL %' OR a.addr_sp LIKE '% JLN %' OR a.addr_sp LIKE '% JALAN %'
                 OR a.addr_sp LIKE '% GG %' OR a.addr_sp LIKE '% GANG %' OR a.addr_sp LIKE '% LORONG %' OR a.addr_sp LIKE '% LRG %'
                 OR a.addr_sp LIKE '% PERUM %' OR a.addr_sp LIKE '% PERUMAHAN %' OR a.addr_sp LIKE '% KOMP %' OR a.addr_sp LIKE '% KOMPLEK %' OR a.addr_sp LIKE '% KOMPLEKS %'
                 OR a.addr_sp LIKE '% CLUSTER %' OR a.addr_sp LIKE '% RESIDENCE %' OR a.addr_sp LIKE '% TAMAN %' OR a.addr_sp LIKE '% BUKIT %'
                 OR a.addr_sp LIKE '% VILLA %' OR a.addr_sp LIKE '% VILA %' OR a.addr_sp LIKE '% GRAHA %' OR a.addr_sp LIKE '% GRIYA %'
                 OR a.addr_sp LIKE '% PURI %' OR a.addr_sp LIKE '% BUMI %' OR a.addr_sp LIKE '% REGENCY %' OR a.addr_sp LIKE '% GARDEN %' OR a.addr_sp LIKE '% PARK %'
                 OR a.addr_sp LIKE '% KP %' OR a.addr_sp LIKE '% KMP %' OR a.addr_sp LIKE '% KAMPUNG %' OR a.addr_sp LIKE '% DUSUN %' OR a.addr_sp LIKE '% DSN %' OR a.addr_sp LIKE '% BANJAR %'
                 OR a.addr_sp LIKE '% APT %' OR a.addr_sp LIKE '% APARTEMEN %' OR a.addr_sp LIKE '% APARTEMENT %' OR a.addr_sp LIKE '% TOWER %' OR a.addr_sp LIKE '% TWR %'
                 OR a.addr_sp LIKE '% GEDUNG %' OR a.addr_sp LIKE '% GDG %' OR a.addr_sp LIKE '% MENARA %' OR a.addr_sp LIKE '% PLAZA %' OR a.addr_sp LIKE '% WISMA %'
                 OR a.addr_sp LIKE '% RUKO %' OR a.addr_sp LIKE '% RUKAN %' OR a.addr_sp LIKE '% LT %' OR a.addr_sp LIKE '% LANTAI %' OR a.addr_sp LIKE '% FLOOR %'
                 OR a.addr_sp LIKE '% SUITE %' OR a.addr_sp LIKE '% UNIT %' OR a.addr_sp LIKE '% KANTOR %' OR a.addr_sp LIKE '% OFFICE %'
                 OR a.addr_sp LIKE '% NO %' OR a.addr_sp LIKE '% NOMOR %' OR a.addr_sp LIKE '% BLOK %' OR a.addr_sp LIKE '% BLK %' OR a.addr_sp LIKE '% KAV %' OR a.addr_sp LIKE '% KAVLING %'
                 OR a.addr_sp LIKE '% RT %' OR a.addr_sp LIKE '% RW %'
                 OR a.full_addr LIKE '%RT[0-9]%' OR a.full_addr LIKE '%RW[0-9]%' OR a.full_addr LIKE '%NO[0-9]%' OR a.full_addr LIKE '%[0-9][0-9]/[0-9][0-9]%'
             )                                                              THEN 0
        WHEN NOT (
                 a.addr_sp LIKE '% NO [0-9]%' OR a.addr_sp LIKE '% NO [A-Z][0-9]%'
                 OR a.addr_sp LIKE '% BLOK [A-Z0-9]%' OR a.addr_sp LIKE '% BLK [A-Z0-9]%' OR a.addr_sp LIKE '% KAV [A-Z0-9]%'
                 OR a.addr_sp LIKE '% RT [0-9]%' OR a.addr_sp LIKE '% RW [0-9]%'
                 OR a.addr_sp LIKE '% LT [0-9]%' OR a.addr_sp LIKE '% LANTAI [0-9]%' OR a.addr_sp LIKE '% UNIT [A-Z0-9]%' OR a.addr_sp LIKE '% SUITE [A-Z0-9]%'
                 OR a.full_addr LIKE '%RT[0-9]%' OR a.full_addr LIKE '%NO[0-9]%' OR a.full_addr LIKE '%[0-9]/[0-9]%'
                 OR a.addr_sp LIKE '% [0-9] %' OR a.addr_sp LIKE '% [0-9][0-9] %' OR a.addr_sp LIKE '% [0-9][0-9][0-9] %'
                 OR a.addr_sp LIKE '% [A-Z][0-9] %' OR a.addr_sp LIKE '% [A-Z][0-9][0-9] %'
             )                                                              THEN 0
        WHEN a.zip_cand <> '' AND z.zip5 IS NULL                            THEN 0
        WHEN z.zip5 IS NULL AND r1.reg_name IS NULL AND r2.reg_name IS NULL
             AND NOT (
                 a.addr_sp LIKE '% KEL %' OR a.addr_sp LIKE '% KELURAHAN %' OR a.addr_sp LIKE '% DESA %' OR a.addr_sp LIKE '% DS %'
                 OR a.addr_sp LIKE '% KEC %' OR a.addr_sp LIKE '% KECAMATAN %' OR a.addr_sp LIKE '% KCMTN %'
                 OR a.addr_sp LIKE '% KL %' OR a.addr_sp LIKE '% KC %' OR a.addr_sp LIKE '% KAB %' OR a.addr_sp LIKE '% KABUPATEN %' OR a.addr_sp LIKE '% KOTA %'
                 OR a.full_addr LIKE '%KELURAHAN%' OR a.full_addr LIKE '%KECAMATAN%' OR a.full_addr LIKE '%KEL.%' OR a.full_addr LIKE '%KEC.%'
                 OR a.addr_sp LIKE '% JAKARTA %' OR a.addr_sp LIKE '% JKT %' OR a.addr_sp LIKE '% JAKSEL %' OR a.addr_sp LIKE '% JAKPUS %' OR a.addr_sp LIKE '% JAKBAR %' OR a.addr_sp LIKE '% JAKTIM %' OR a.addr_sp LIKE '% JAKUT %'
                 OR a.addr_sp LIKE '% TANGSEL %' OR a.addr_sp LIKE '% JOGJA %' OR a.addr_sp LIKE '% SOLO %'
                 OR a.addr_sp LIKE '% JABAR %' OR a.addr_sp LIKE '% JATENG %' OR a.addr_sp LIKE '% JATIM %'
             )                                                              THEN 0
        ELSE 1
    END) AS addr_ok
INTO #cif_addr
FROM #stage_addr a
LEFT JOIN #ref_zip z     ON z.zip5      = a.zip_cand
LEFT JOIN #ref_region r1 ON r1.reg_name = a.last_1w
LEFT JOIN #ref_region r2 ON r2.reg_name = a.last_2w
GROUP BY a.cif;

DROP TABLE IF EXISTS #stage_addr;
CREATE CLUSTERED INDEX IX_cif_addr ON #cif_addr(cif);


/* ============================================================================
   STEP 4: GABUNGKAN HP + EMAIL + ALAMAT + BALANCE -> #cif_final
   ============================================================================ */
DROP TABLE IF EXISTS #cif_final;

SELECT
    h.cif,
    h.hp_ok,
    COALESCE(e.em_ok, 0)   AS em_ok,
    COALESCE(a.addr_ok, 0) AS addr_ok,
    CASE WHEN h.hp_ok = 1 AND COALESCE(e.em_ok, 0) = 1 AND COALESCE(a.addr_ok, 0) = 1 THEN 0 ELSE 1 END AS is_rungkad,
    (1 - h.hp_ok) + (1 - COALESCE(e.em_ok, 0)) + (1 - COALESCE(a.addr_ok, 0)) AS fail_count,
    COALESCE(NULLIF(CONCAT_WS(' + ',
        CASE WHEN h.hp_ok = 0 THEN 'HP' END,
        CASE WHEN COALESCE(e.em_ok, 0) = 0 THEN 'EMAIL' END,
        CASE WHEN COALESCE(a.addr_ok, 0) = 0 THEN 'ALAMAT' END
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
    SUM(CASE WHEN f.hp_ok = 0 THEN 1 ELSE 0 END)                                        AS kena_hp,
    SUM(CASE WHEN f.em_ok = 0 THEN 1 ELSE 0 END)                                        AS kena_email,
    SUM(CASE WHEN f.addr_ok = 0 THEN 1 ELSE 0 END)                                      AS kena_alamat,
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
    SUM(CASE WHEN hp_ok = 0 THEN 1 ELSE 0 END)                                          AS kena_hp,
    SUM(CASE WHEN em_ok = 0 THEN 1 ELSE 0 END)                                          AS kena_email,
    SUM(CASE WHEN addr_ok = 0 THEN 1 ELSE 0 END)                                        AS kena_alamat,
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
