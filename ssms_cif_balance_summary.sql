/* ============================================================================
   SUMMARY DATA QUALITY LEVEL CIF + LEFT JOIN BALANCE (TERPISAH PER BAGIAN)
   ============================================================================
   - Granularity : 1 baris = 1 CIF (best-status wins per kolom:
                   4. VALID > 3. SUSPECT / PERLU CLEANUP > 2. INVALID > 1. NULL / BLANK)
   - Balance join: 1 CIF = 1 baris di tabel balance; NULL dianggap 0.
                   casatd_bal_idr = total balance (sudah sum dari saving + ca + td + bond).
   - Struktur    : 11 query terpisah (Bagian 0 Overall + Bagian 1..9 per kolom + Bagian 10 Alamat)
                   agar bisa di-blok dan dijalankan satu per satu di SSMS.
   - Keamanan    : 100% READ-ONLY, ZERO-PII (hanya angka agregat), tanpa CROSS APPLY.
   - Email       : domain email.com & mail.com dianggap VALID (dikeluarkan dari dummy).

   CARA PAKAI DI SSMS:
   1. Tekan Ctrl + H (Find & Replace):
      - Ganti dbo.NAMA_TABEL         -> schema.tabel nasabah Anda (base CIF)
      - Ganti dbo.NAMA_TABEL_BALANCE -> schema.tabel balance Anda
      - Ganti dbo.NAMA_TABEL_ALAMAT  -> schema.tabel alamat Anda (khusus Bagian 10)
      - (Bagian 10 memakai referensi wilayah t1_rep.p_CFPAR2; ganti jika nama tabel ref berbeda)
   2. Blok/sorot bagian yang ingin dijalankan, lalu tekan F5.
   ============================================================================ */


/* ============================================================================
   BAGIAN 0: OVERALL (GABUNGAN 9 KOLOM) — LEVEL CIF + BALANCE
   ============================================================================ */
WITH base_clean AS (
    SELECT
        cif_clean,
        hp_trim,
        hp_s,
        REPLACE(hp_s, '+', '') AS hp_d,
        CASE
            WHEN hp_s LIKE '+628%' THEN '0' + SUBSTRING(hp_s, 4, 50)
            WHEN hp_s LIKE '628%'  THEN '0' + SUBSTRING(hp_s, 3, 50)
            WHEN hp_s LIKE '08%'   THEN hp_s
            ELSE ''
        END AS hp_norm,
        e,
        LEFT(e, CASE WHEN at_pos > 1 THEN at_pos - 1 ELSE 0 END)            AS local_part,
        CASE WHEN at_pos > 0 THEN SUBSTRING(e, at_pos + 1, 100) ELSE '' END AS domain_part,
        ktp_trim,
        ktp_s,
        CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 7, 2) AS INT) END  AS nik_dd,
        CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 9, 2) AS INT) END  AS nik_mm,
        CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 11, 2) AS INT) END AS nik_yy,
        npwp_trim,
        npwp_s,
        sid_clean,
        CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
             THEN TRY_CAST(SUBSTRING(sid_clean, 4, 2) AS INT) END AS sid_dd,
        CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
             THEN TRY_CAST(SUBSTRING(sid_clean, 6, 2) AS INT) END AS sid_mm,
        birthdate,
        CASE
            WHEN birthdate IS NULL THEN NULL
            ELSE (CONVERT(INT, CONVERT(CHAR(8), GETDATE(), 112))
                - CONVERT(INT, CONVERT(CHAR(8), birthdate, 112))) / 10000
        END AS umur,
        sex,
        nm_clean,
        mn_clean
    FROM (
        SELECT
            cif_clean, hp_trim, hp_s, e, CHARINDEX('@', e) AS at_pos,
            ktp_trim, ktp_s, npwp_trim, npwp_s, sid_clean, birthdate, sex, nm_clean, mn_clean
        FROM (
            SELECT
                LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                  AS cif_clean,
                LTRIM(RTRIM(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                   AS hp_trim,
                REPLACE(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13) + '-().', '       '), ' ', '')  AS hp_s,
                LOWER(LTRIM(RTRIM(TRANSLATE(email, CHAR(9) + CHAR(10) + CHAR(13), '   '))))         AS e,
                LTRIM(RTRIM(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                  AS ktp_trim,
                REPLACE(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '')     AS ktp_s,
                LTRIM(RTRIM(TRANSLATE(npwp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                 AS npwp_trim,
                REPLACE(TRANSLATE(npwp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '')    AS npwp_s,
                UPPER(LTRIM(RTRIM(TRANSLATE(sid, CHAR(9) + CHAR(10) + CHAR(13), '   '))))           AS sid_clean,
                birthdate,
                sex,
                UPPER(LTRIM(RTRIM(TRANSLATE(name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))          AS nm_clean,
                UPPER(LTRIM(RTRIM(TRANSLATE(mother_name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))   AS mn_clean
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
            WHERE cif IS NOT NULL
        ) t1
        WHERE cif_clean <> ''
    ) t2
),
cif_ranks AS (
    SELECT
        t.cif_clean,
        MAX(CASE
            WHEN t.hp_trim IS NULL OR t.hp_trim = ''                            THEN 1
            WHEN t.hp_d = ''
                 OR (LEFT(t.hp_d, 1) = '0' AND t.hp_d NOT LIKE '%[^0]%')
                 OR (LEN(t.hp_d) >= 2 AND LEFT(t.hp_d, 1) = RIGHT(t.hp_d, 1) AND REPLACE(t.hp_d, LEFT(t.hp_d, 1), '') = '')
                 OR UPPER(t.hp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'NO HP', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR (LEN(t.hp_trim) >= 2 AND LEFT(t.hp_trim, 1) = RIGHT(t.hp_trim, 1) AND REPLACE(t.hp_trim, LEFT(t.hp_trim, 1), '') = '')
                 OR t.hp_trim LIKE '%[/,;]%'
                 OR t.hp_trim LIKE '%[0-9][Ee][+-][0-9]%'
                 OR t.hp_d LIKE '%[^0-9]%' OR CHARINDEX('+', t.hp_s, 2) > 0
                 OR LEN(t.hp_d) < 9 OR LEN(t.hp_d) > 15                         THEN 2
            WHEN t.hp_s LIKE '+6208%' OR t.hp_s LIKE '6208%' OR t.hp_s LIKE '00628%'
                 OR (t.hp_s LIKE '8%' AND LEN(t.hp_d) BETWEEN 9 AND 13)
                 OR (t.hp_s LIKE '0%' AND t.hp_s NOT LIKE '08%')
                 OR t.hp_norm = ''                                              THEN 3
            WHEN LEN(t.hp_norm) NOT BETWEEN 10 AND 14
                 OR (SUBSTRING(t.hp_norm, 5, 1) = RIGHT(t.hp_norm, 1)
                     AND REPLACE(SUBSTRING(t.hp_norm, 5, 50), SUBSTRING(t.hp_norm, 5, 1), '') = '')
                 OR (SUBSTRING(t.hp_norm, 3, 2) = RIGHT(t.hp_norm, 2)
                     AND REPLACE(SUBSTRING(t.hp_norm, 3, 50), SUBSTRING(t.hp_norm, 3, 2), '') = '')
                 OR v_hp_dum.val IS NOT NULL
                 OR LEFT(t.hp_norm, 3) NOT IN ('081', '082', '083', '085', '087', '088', '089')
                 OR SUBSTRING(t.hp_norm, 4, 1) = '0'                            THEN 2
            ELSE 4
        END) AS hp_r,
        MAX(CASE
            WHEN t.e IS NULL OR t.e = ''                                        THEN 1
            WHEN (LEFT(t.e, 1) = '0' AND t.e NOT LIKE '%[^0]%')
                 OR (LEN(t.e) >= 2 AND LEFT(t.e, 1) = RIGHT(t.e, 1) AND REPLACE(t.e, LEFT(t.e, 1), '') = '')
                 OR v_em_raw.val IS NOT NULL OR v_em_loc.val IS NOT NULL OR v_em_dom.cat IN ('DUMMY', 'SLD')
                 OR (LEN(t.local_part) = 1 AND CHARINDEX('.', t.domain_part) = 2)
                 OR t.e LIKE '%[,;]%' OR CHARINDEX('@', t.domain_part) > 0 OR t.e LIKE '% %'
                 OR t.local_part = '' OR t.domain_part = '' OR CHARINDEX('.', t.domain_part) = 0
                 OR t.e LIKE '%[^a-z0-9._%+@-]%'
                 OR LEFT(t.local_part, 1) = '.' OR RIGHT(t.local_part, 1) = '.' OR t.local_part LIKE '%..%'
                 OR LEFT(t.domain_part, 1) IN ('.', '-') OR RIGHT(t.domain_part, 1) IN ('.', '-')
                 OR t.domain_part LIKE '%..%' OR t.domain_part LIKE '%.-%' OR t.domain_part LIKE '%-.%'
                 OR CHARINDEX('.', REVERSE(t.domain_part)) <= 2
                 OR LEFT(REVERSE(t.domain_part), CASE WHEN CHARINDEX('.', REVERSE(t.domain_part)) > 1 THEN CHARINDEX('.', REVERSE(t.domain_part)) - 1 ELSE 0 END) LIKE '%[^a-z]%'
                                                                                THEN 2
            WHEN v_em_dom.cat IN ('TYPO', 'DISP')                               THEN 3
            ELSE 4
        END) AS em_r,
        MAX(CASE
            WHEN t.ktp_trim IS NULL OR t.ktp_trim = ''                          THEN 1
            WHEN t.ktp_s = ''
                 OR (LEFT(t.ktp_s, 1) = '0' AND t.ktp_s NOT LIKE '%[^0]%')
                 OR (LEN(t.ktp_s) >= 2 AND LEFT(t.ktp_s, 1) = RIGHT(t.ktp_s, 1) AND REPLACE(t.ktp_s, LEFT(t.ktp_s, 1), '') = '')
                 OR UPPER(t.ktp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR t.ktp_s IN ('1234567890123456', '0123456789012345', '9876543210987654')
                 OR t.ktp_trim LIKE '%[0-9][Ee][+-][0-9]%'
                 OR t.ktp_s LIKE '%[^0-9]%' OR LEN(t.ktp_s) <> 16               THEN 2
            WHEN v_prov.val IS NULL
                 OR SUBSTRING(t.ktp_s, 3, 2) = '00' OR SUBSTRING(t.ktp_s, 5, 2) = '00'
                 OR NOT ((t.nik_dd BETWEEN 1 AND 31) OR (t.nik_dd BETWEEN 41 AND 71))
                 OR NOT (t.nik_mm BETWEEN 1 AND 12)
                 OR (t.nik_mm IN (4, 6, 9, 11) AND (CASE WHEN t.nik_dd > 40 THEN t.nik_dd - 40 ELSE t.nik_dd END) > 30)
                 OR (t.nik_mm = 2 AND (CASE WHEN t.nik_dd > 40 THEN t.nik_dd - 40 ELSE t.nik_dd END) > 29)
                 OR (t.nik_mm = 2 AND (CASE WHEN t.nik_dd > 40 THEN t.nik_dd - 40 ELSE t.nik_dd END) = 29 AND (t.nik_yy % 4) <> 0)
                 OR RIGHT(t.ktp_s, 4) = '0000' OR t.ktp_trim <> t.ktp_s         THEN 3
            ELSE 4
        END) AS ktp_r,
        MAX(CASE
            WHEN t.npwp_trim IS NULL OR t.npwp_trim = ''                        THEN 1
            WHEN t.npwp_s = ''
                 OR (LEFT(t.npwp_s, 1) = '0' AND t.npwp_s NOT LIKE '%[^0]%')
                 OR (LEN(t.npwp_s) >= 2 AND LEFT(t.npwp_s, 1) = RIGHT(t.npwp_s, 1) AND REPLACE(t.npwp_s, LEFT(t.npwp_s, 1), '') = '')
                 OR UPPER(t.npwp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO NPWP', 'TIDAK PUNYA', 'KOSONG', 'XXX', 'DUMMY')
                 OR t.npwp_s IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
                 OR t.npwp_trim LIKE '%[0-9][Ee][+-][0-9]%'
                 OR t.npwp_s LIKE '%[^0-9]%' OR LEN(t.npwp_s) NOT IN (15, 16)   THEN 2
            WHEN (LEN(t.npwp_s) = 15 AND (LEFT(t.npwp_s, 2) IN ('00', '01', '02', '03') OR SUBSTRING(t.npwp_s, 3, 6) = '000000' OR SUBSTRING(t.npwp_s, 10, 3) = '000'))
                 OR LEN(t.npwp_s) = 16                                          THEN 3
            ELSE 4
        END) AS npwp_r,
        MAX(CASE
            WHEN t.sid_clean IS NULL OR t.sid_clean = ''                        THEN 1
            WHEN (LEFT(t.sid_clean, 1) = '0' AND t.sid_clean NOT LIKE '%[^0]%')
                 OR (LEN(t.sid_clean) >= 2 AND LEFT(t.sid_clean, 1) = RIGHT(t.sid_clean, 1) AND REPLACE(t.sid_clean, LEFT(t.sid_clean, 1), '') = '')
                 OR t.sid_clean IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO SID', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR t.sid_clean LIKE '%[^A-Z0-9]%' OR LEN(t.sid_clean) <> 15    THEN 2
            WHEN t.sid_dd IS NULL                                               THEN 3
            WHEN SUBSTRING(t.sid_clean, 4, 1) = RIGHT(t.sid_clean, 1)
                 AND REPLACE(SUBSTRING(t.sid_clean, 4, 12), SUBSTRING(t.sid_clean, 4, 1), '') = '' THEN 2
            WHEN LEFT(t.sid_clean, 2) IN ('CP', 'MF', 'IB', 'IF', 'SC', 'IS', 'PF', 'FD', 'OT')
                 AND SUBSTRING(t.sid_clean, 3, 1) IN ('D', 'F')                 THEN 3
            WHEN LEFT(t.sid_clean, 3) NOT IN ('IDD', 'IDF')                     THEN 2
            WHEN NOT (t.sid_dd BETWEEN 1 AND 31) OR NOT (t.sid_mm BETWEEN 1 AND 12)
                 OR (t.sid_mm IN (4, 6, 9, 11) AND t.sid_dd > 30)
                 OR (t.sid_mm = 2 AND t.sid_dd > 29)                            THEN 3
            ELSE 4
        END) AS sid_r,
        MAX(CASE
            WHEN t.birthdate IS NULL                                            THEN 1
            WHEN t.birthdate > CAST(GETDATE() AS DATE) OR t.birthdate < '1900-01-01' THEN 2
            WHEN t.birthdate IN ('1900-01-01', '1900-01-02', '1901-01-01', '1970-01-01', '1999-12-31', '2000-01-01')
                 OR t.umur > 100 OR t.umur < 17                                 THEN 3
            ELSE 4
        END) AS bd_r,
        MAX(CASE
            WHEN t.sex IS NULL OR LTRIM(RTRIM(t.sex)) = ''                      THEN 1
            WHEN t.sex COLLATE Latin1_General_BIN2 IN ('M', 'F')                THEN 4
            WHEN UPPER(LTRIM(RTRIM(t.sex))) IN ('M', 'F')                       THEN 3
            ELSE 2
        END) AS sex_r,
        MAX(CASE
            WHEN t.nm_clean IS NULL OR t.nm_clean = ''                          THEN 1
            WHEN t.nm_clean NOT LIKE '%[A-Z]%' OR v_nm_dum.val IS NOT NULL
                 OR (LEN(t.nm_clean) >= 2 AND LEFT(t.nm_clean, 1) = RIGHT(t.nm_clean, 1) AND REPLACE(t.nm_clean, LEFT(t.nm_clean, 1), '') = '')
                                                                                THEN 2
            WHEN LEN(t.nm_clean) <= 2 OR t.nm_clean LIKE '%[0-9]%' OR t.nm_clean LIKE '%[^A-Z0-9 .,''()/-]%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PT %' OR (' ' + t.nm_clean + ' ') LIKE '% PT.%' OR (' ' + t.nm_clean + ' ') LIKE '%,PT %' OR (' ' + t.nm_clean + ' ') LIKE '% PT,%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% CV %' OR (' ' + t.nm_clean + ' ') LIKE '% CV.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% UD %' OR (' ' + t.nm_clean + ' ') LIKE '% UD.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PD %' OR (' ' + t.nm_clean + ' ') LIKE '% PD.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% TBK %' OR (' ' + t.nm_clean + ' ') LIKE '% TBK.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% FIRMA %' OR (' ' + t.nm_clean + ' ') LIKE '% PERUM %' OR (' ' + t.nm_clean + ' ') LIKE '% PERUSDA %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% YAYASAN %' OR (' ' + t.nm_clean + ' ') LIKE '% KOPERASI %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PERSERO %' OR (' ' + t.nm_clean + ' ') LIKE '% BANK %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PEMKAB %' OR (' ' + t.nm_clean + ' ') LIKE '% PEMKOT %' OR (' ' + t.nm_clean + ' ') LIKE '% PEMPROV %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% DINAS %' OR (' ' + t.nm_clean + ' ') LIKE '% RUMAH SAKIT %' OR (' ' + t.nm_clean + ' ') LIKE '% UNIVERSITAS %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% DANA PENSIUN %' OR (' ' + t.nm_clean + ' ') LIKE '% REKSA DANA %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% LTD %' OR (' ' + t.nm_clean + ' ') LIKE '% PTE %' OR (' ' + t.nm_clean + ' ') LIKE '% CORP %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% LLC %' OR (' ' + t.nm_clean + ' ') LIKE '% INC %' OR (' ' + t.nm_clean + ' ') LIKE '% GMBH %'
                                                                                THEN 3
            ELSE 4
        END) AS nm_r,
        MAX(CASE
            WHEN t.mn_clean IS NULL OR t.mn_clean = ''                          THEN 1
            WHEN t.mn_clean NOT LIKE '%[A-Z]%' OR v_mn_dum.val IS NOT NULL
                 OR (LEN(t.mn_clean) >= 2 AND LEFT(t.mn_clean, 1) = RIGHT(t.mn_clean, 1) AND REPLACE(t.mn_clean, LEFT(t.mn_clean, 1), '') = '')
                                                                                THEN 2
            WHEN LEN(t.mn_clean) <= 2 OR t.mn_clean LIKE '%[0-9]%' OR t.mn_clean LIKE '%[^A-Z0-9 .,''()/-]%'
                 OR (t.nm_clean IS NOT NULL AND t.nm_clean <> '' AND t.mn_clean = t.nm_clean)
                                                                                THEN 3
            ELSE 4
        END) AS mn_r
    FROM base_clean t
    LEFT JOIN (VALUES
        ('0812345678'), ('08123456789'), ('081234567890'), ('081234567891'),
        ('081234567899'), ('080123456789'), ('08987654321'), ('089876543210')
    ) v_hp_dum(val) ON v_hp_dum.val = t.hp_norm
    LEFT JOIN (VALUES
        ('-'), ('.'), ('na'), ('n/a'), ('none'), ('null'), ('tidak ada'), ('tidakada'),
        ('noemail'), ('no email'), ('belum ada'), ('belumada'), ('kosong'), ('xxx'), ('test'), ('dummy')
    ) v_em_raw(val) ON v_em_raw.val = t.e
    LEFT JOIN (VALUES
        ('noemail'), ('no_email'), ('no-email'), ('nomail'), ('no_mail'), ('tanpaemail'),
        ('none'), ('null'), ('na'), ('tidakada'), ('tidak_ada'), ('tidak-ada'),
        ('belumada'), ('belum_ada'), ('belum-ada'), ('kosong'), ('test'), ('testing'),
        ('dummy'), ('xxx'), ('xxxx'), ('0000'), ('00000'), ('abc'), ('abcd'),
        ('asdf'), ('qwerty'), ('123'), ('1234'), ('12345'), ('123456'), ('anonim')
    ) v_em_loc(val) ON v_em_loc.val = t.local_part
    LEFT JOIN (VALUES
        ('test.com', 'DUMMY'), ('dummy.com', 'DUMMY'), ('example.com', 'DUMMY'),
        ('noemail.com', 'DUMMY'), ('none.com', 'DUMMY'), ('na.com', 'DUMMY'),
        ('xxx.com', 'DUMMY'), ('a.com', 'DUMMY'), ('b.c', 'DUMMY'), ('abc.com', 'DUMMY'), ('xyz.com', 'DUMMY'),
        ('co.id', 'SLD'), ('or.id', 'SLD'), ('ac.id', 'SLD'), ('go.id', 'SLD'), ('net.id', 'SLD'),
        ('web.id', 'SLD'), ('sch.id', 'SLD'), ('biz.id', 'SLD'), ('my.id', 'SLD'), ('com.sg', 'SLD'), ('co.uk', 'SLD'),
        ('gamil.com', 'TYPO'), ('gmial.com', 'TYPO'), ('gmal.com', 'TYPO'), ('gmaill.com', 'TYPO'),
        ('gnail.com', 'TYPO'), ('gimail.com', 'TYPO'), ('gmail.con', 'TYPO'), ('gmail.co', 'TYPO'),
        ('gmail.cm', 'TYPO'), ('gmail.cmo', 'TYPO'), ('gmail.om', 'TYPO'), ('gmail.cim', 'TYPO'),
        ('gmail.id', 'TYPO'), ('gmail.co.id', 'TYPO'), ('yaho.com', 'TYPO'), ('yahooo.com', 'TYPO'),
        ('yhoo.com', 'TYPO'), ('yahho.com', 'TYPO'), ('yahoo.con', 'TYPO'), ('yahoo.co', 'TYPO'),
        ('yahoo.cm', 'TYPO'), ('yaho.co.id', 'TYPO'), ('yahoo.co.i', 'TYPO'), ('ymail.con', 'TYPO'),
        ('hotmial.com', 'TYPO'), ('hotmal.com', 'TYPO'), ('hotmail.con', 'TYPO'), ('hotmail.co', 'TYPO'),
        ('outlok.com', 'TYPO'), ('outlook.con', 'TYPO'), ('icloud.con', 'TYPO'), ('iclud.com', 'TYPO'),
        ('mailinator.com', 'DISP'), ('yopmail.com', 'DISP'), ('guerrillamail.com', 'DISP'),
        ('10minutemail.com', 'DISP'), ('tempmail.com', 'DISP'), ('temp-mail.org', 'DISP'),
        ('throwaway.email', 'DISP'), ('sharklasers.com', 'DISP'), ('trashmail.com', 'DISP'),
        ('dispostable.com', 'DISP'), ('getnada.com', 'DISP'), ('maildrop.cc', 'DISP')
    ) v_em_dom(val, cat) ON v_em_dom.val = t.domain_part
    LEFT JOIN (VALUES
        ('11'),('12'),('13'),('14'),('15'),('16'),('17'),('18'),('19'),('21'),
        ('31'),('32'),('33'),('34'),('35'),('36'),('51'),('52'),('53'),
        ('61'),('62'),('63'),('64'),('65'),('71'),('72'),('73'),('74'),('75'),('76'),
        ('81'),('82'),('91'),('92'),('93'),('94'),('95'),('96')
    ) v_prov(val) ON v_prov.val = LEFT(t.ktp_s, 2)
    LEFT JOIN (VALUES
        ('NA'), ('N/A'), ('NONE'), ('NULL'), ('UNKNOWN'), ('TIDAK ADA'), ('TIDAK DIKETAHUI'),
        ('BELUM ADA'), ('KOSONG'), ('TEST'), ('TESTING'), ('DUMMY'), ('XXX'), ('XXXX'),
        ('ANON'), ('ANONIM'), ('ANONYMOUS'), ('NO NAME'), ('NONAME'), ('TANPA NAMA'),
        ('NASABAH'), ('CUSTOMER'), ('CLIENT'), ('USER'), ('ADMIN'),
        ('BAPAK'), ('IBU'), ('TUAN'), ('NYONYA'), ('NONA'), ('MR'), ('MRS'), ('MISS'), ('MISTER'),
        ('ASDF'), ('ASDFG'), ('ASDFGH'), ('ASDFGHJKL'), ('QWERTY'), ('QWER'), ('ZXCV'), ('ABCD'), ('ABCDE')
    ) v_nm_dum(val) ON v_nm_dum.val = t.nm_clean
    LEFT JOIN (VALUES
        ('NA'), ('N/A'), ('NONE'), ('NULL'), ('UNKNOWN'), ('TIDAK ADA'), ('TIDAK DIKETAHUI'),
        ('BELUM ADA'), ('KOSONG'), ('TEST'), ('DUMMY'), ('XXX'), ('XXXX'),
        ('IBU'), ('MAMA'), ('MAMAH'), ('BUNDA'), ('ORANG TUA'), ('ALM'), ('ALMARHUMAH'),
        ('NY'), ('NYONYA'), ('MRS'), ('MOTHER'), ('MOM'),
        ('ASDF'), ('ASDFG'), ('ASDFGHJKL'), ('QWERTY'), ('QWER'), ('ZXCV'), ('ABCD')
    ) v_mn_dum(val) ON v_mn_dum.val = t.mn_clean
    GROUP BY t.cif_clean
),
joined AS (
    SELECT
        CASE
            WHEN 2 IN (c.hp_r, c.em_r, c.ktp_r, c.npwp_r, c.sid_r, c.bd_r, c.sex_r, c.nm_r, c.mn_r) THEN '1. ADA INVALID (min. 1 kolom dummy/salah format)'
            WHEN 3 IN (c.hp_r, c.em_r, c.ktp_r, c.npwp_r, c.sid_r, c.bd_r, c.sex_r, c.nm_r, c.mn_r) THEN '2. ADA SUSPECT (tanpa invalid, min. 1 kolom suspect)'
            WHEN 1 IN (c.hp_r, c.em_r, c.ktp_r, c.npwp_r, c.sid_r, c.bd_r, c.sex_r, c.nm_r, c.mn_r) THEN '3. VALID TAPI ADA NULL/KOSONG (tanpa invalid/suspect)'
            ELSE '4. LENGKAP & SEMUA VALID (9/9 kolom valid)'
        END AS status_cif,
        -- shortcut: diasumsikan 1 CIF = 1 baris di tabel balance; casatd_bal_idr sudah total (saving+ca+td+bond)
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM cif_ranks c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK)
        ON b.cif = c.cif_clean -- ubah ke LTRIM(RTRIM(b.cif)) jika cif di tabel balance ada spasi
)
SELECT
    status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY status_cif
ORDER BY status_cif DESC;


/* ============================================================================
   BAGIAN 1: HP — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        t.cif_clean,
        MAX(CASE
            WHEN t.hp_trim IS NULL                                              THEN '1|01. NULL'
            WHEN t.hp_trim = ''                                                 THEN '1|02. BLANK / SPASI'
            WHEN t.hp_d = ''                                                    THEN '2|05. INVALID - DUMMY / TEKS PLACEHOLDER'
            WHEN LEFT(t.hp_d, 1) = '0' AND t.hp_d NOT LIKE '%[^0]%'             THEN '2|03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(t.hp_d) >= 2 AND LEFT(t.hp_d, 1) = RIGHT(t.hp_d, 1)
                 AND REPLACE(t.hp_d, LEFT(t.hp_d, 1), '') = ''                  THEN '2|04. INVALID - ANGKA BERULANG (1111.../8888.../9999...)'
            WHEN UPPER(t.hp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'NO HP', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR (LEN(t.hp_trim) >= 2 AND LEFT(t.hp_trim, 1) = RIGHT(t.hp_trim, 1) AND REPLACE(t.hp_trim, LEFT(t.hp_trim, 1), '') = '')
                                                                                THEN '2|05. INVALID - DUMMY / TEKS PLACEHOLDER'
            WHEN t.hp_trim LIKE '%[/,;]%'                                       THEN '2|06. INVALID - MULTIPLE NOMOR DALAM 1 CELL'
            WHEN t.hp_trim LIKE '%[0-9][Ee][+-][0-9]%'                          THEN '2|07. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN t.hp_d LIKE '%[^0-9]%' OR CHARINDEX('+', t.hp_s, 2) > 0        THEN '2|08. INVALID - MENGANDUNG HURUF / SIMBOL ANEH'
            WHEN LEN(t.hp_d) < 9                                                THEN '2|10. INVALID - TERLALU PENDEK (< 9 DIGIT)'
            WHEN LEN(t.hp_d) > 15                                               THEN '2|11. INVALID - TERLALU PANJANG (> 15 DIGIT)'
            WHEN t.hp_s LIKE '+6208%' OR t.hp_s LIKE '6208%' OR t.hp_s LIKE '00628%'
                                                                                THEN '3|13. SUSPECT - FORMAT +6208 / 6208 / 00628 (PERLU NORMALISASI)'
            WHEN t.hp_s LIKE '8%' AND LEN(t.hp_d) BETWEEN 9 AND 13              THEN '3|14. SUSPECT - KURANG ANGKA 0 DI DEPAN (diawali 8, mis. 812...)'
            WHEN t.hp_s LIKE '0%' AND t.hp_s NOT LIKE '08%'                     THEN '3|15. SUSPECT - TELEPON RUMAH / LANDLINE (021/022/dll)'
            WHEN t.hp_norm = ''                                                 THEN '3|16. SUSPECT - NOMOR LUAR NEGERI / PREFIX LAIN'
            WHEN LEN(t.hp_norm) < 10                                            THEN '2|10. INVALID - TERLALU PENDEK (< 10 DIGIT 08xx)'
            WHEN LEN(t.hp_norm) > 14                                            THEN '2|11. INVALID - TERLALU PANJANG (> 14 DIGIT 08xx)'
            WHEN (SUBSTRING(t.hp_norm, 5, 1) = RIGHT(t.hp_norm, 1)
                  AND REPLACE(SUBSTRING(t.hp_norm, 5, 50), SUBSTRING(t.hp_norm, 5, 1), '') = '')
                 OR (SUBSTRING(t.hp_norm, 3, 2) = RIGHT(t.hp_norm, 2)
                     AND REPLACE(SUBSTRING(t.hp_norm, 3, 50), SUBSTRING(t.hp_norm, 3, 2), '') = '')
                 OR v_hp_dum.val IS NOT NULL                                    THEN '2|09. INVALID - POLA HP DUMMY (08000.../0812000.../08123456789)'
            WHEN LEFT(t.hp_norm, 3) NOT IN ('081', '082', '083', '085', '087', '088', '089')
                 OR SUBSTRING(t.hp_norm, 4, 1) = '0'                            THEN '2|12. INVALID - PREFIX OPERATOR TIDAK TERDAFTAR (080x/084x/086x/08x0)'
            ELSE                                                                     '4|17. VALID - HP INDONESIA (08xx / 628xx / +628xx, 10-14 DIGIT)'
        END) AS best_code
    FROM (
        SELECT
            cif_clean, hp_trim, hp_s,
            REPLACE(hp_s, '+', '') AS hp_d,
            CASE
                WHEN hp_s LIKE '+628%' THEN '0' + SUBSTRING(hp_s, 4, 50)
                WHEN hp_s LIKE '628%'  THEN '0' + SUBSTRING(hp_s, 3, 50)
                WHEN hp_s LIKE '08%'   THEN hp_s
                ELSE ''
            END AS hp_norm
        FROM (
            SELECT
                LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                  AS cif_clean,
                LTRIM(RTRIM(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                   AS hp_trim,
                REPLACE(TRANSLATE(hp, CHAR(9) + CHAR(10) + CHAR(13) + '-().', '       '), ' ', '')  AS hp_s
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
            WHERE cif IS NOT NULL
        ) t1
        WHERE cif_clean <> ''
    ) t
    LEFT JOIN (VALUES
        ('0812345678'), ('08123456789'), ('081234567890'), ('081234567891'),
        ('081234567899'), ('080123456789'), ('08987654321'), ('089876543210')
    ) v_hp_dum(val) ON v_hp_dum.val = t.hp_norm
    GROUP BY t.cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 2: EMAIL — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        t.cif_clean,
        MAX(CASE
            WHEN t.e IS NULL                                                    THEN '1|01. NULL'
            WHEN t.e = ''                                                       THEN '1|02. BLANK / SPASI'
            WHEN LEFT(t.e, 1) = '0' AND t.e NOT LIKE '%[^0]%'                   THEN '2|03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(t.e) >= 2 AND LEFT(t.e, 1) = RIGHT(t.e, 1) AND REPLACE(t.e, LEFT(t.e, 1), '') = ''
                                                                                THEN '2|04. INVALID - KARAKTER BERULANG (---- / xxxx)'
            WHEN v_em_raw.val IS NOT NULL OR v_em_loc.val IS NOT NULL OR v_em_dom.cat = 'DUMMY'
                 OR (LEN(t.local_part) = 1 AND CHARINDEX('.', t.domain_part) = 2)
                                                                                THEN '2|05. INVALID - DUMMY / PLACEHOLDER'
            WHEN t.e LIKE '%[,;]%' OR CHARINDEX('@', t.domain_part) > 0         THEN '2|06. INVALID - MULTIPLE EMAIL DALAM 1 CELL'
            WHEN t.e LIKE '% %'                                                 THEN '2|07. INVALID - MENGANDUNG SPASI'
            WHEN t.local_part = '' OR t.domain_part = '' OR CHARINDEX('.', t.domain_part) = 0
                 OR t.e LIKE '%[^a-z0-9._%+@-]%'
                 OR LEFT(t.local_part, 1) = '.' OR RIGHT(t.local_part, 1) = '.' OR t.local_part LIKE '%..%'
                 OR LEFT(t.domain_part, 1) IN ('.', '-') OR RIGHT(t.domain_part, 1) IN ('.', '-')
                 OR t.domain_part LIKE '%..%' OR t.domain_part LIKE '%.-%' OR t.domain_part LIKE '%-.%'
                 OR v_em_dom.cat = 'SLD'
                 OR CHARINDEX('.', REVERSE(t.domain_part)) <= 2
                 OR LEFT(REVERSE(t.domain_part), CASE WHEN CHARINDEX('.', REVERSE(t.domain_part)) > 1 THEN CHARINDEX('.', REVERSE(t.domain_part)) - 1 ELSE 0 END) LIKE '%[^a-z]%'
                                                                                THEN '2|08. INVALID - FORMAT EMAIL TIDAK VALID'
            WHEN v_em_dom.cat = 'TYPO'                                          THEN '3|09. SUSPECT - TYPO DOMAIN POPULER (gamil/yaho/gmail.con/dll)'
            WHEN v_em_dom.cat = 'DISP'                                          THEN '3|10. SUSPECT - DISPOSABLE / BURNER EMAIL'
            ELSE                                                                     '4|11. VALID - FORMAT EMAIL STANDAR'
        END) AS best_code
    FROM (
        SELECT
            cif_clean, e,
            LEFT(e, CASE WHEN at_pos > 1 THEN at_pos - 1 ELSE 0 END)            AS local_part,
            CASE WHEN at_pos > 0 THEN SUBSTRING(e, at_pos + 1, 100) ELSE '' END AS domain_part
        FROM (
            SELECT cif_clean, e, CHARINDEX('@', e) AS at_pos
            FROM (
                SELECT
                    LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))          AS cif_clean,
                    LOWER(LTRIM(RTRIM(TRANSLATE(email, CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS e
                FROM dbo.NAMA_TABEL WITH (NOLOCK)
                WHERE cif IS NOT NULL
            ) t1
            WHERE cif_clean <> ''
        ) t2
    ) t
    LEFT JOIN (VALUES
        ('-'), ('.'), ('na'), ('n/a'), ('none'), ('null'), ('tidak ada'), ('tidakada'),
        ('noemail'), ('no email'), ('belum ada'), ('belumada'), ('kosong'), ('xxx'), ('test'), ('dummy')
    ) v_em_raw(val) ON v_em_raw.val = t.e
    LEFT JOIN (VALUES
        ('noemail'), ('no_email'), ('no-email'), ('nomail'), ('no_mail'), ('tanpaemail'),
        ('none'), ('null'), ('na'), ('tidakada'), ('tidak_ada'), ('tidak-ada'),
        ('belumada'), ('belum_ada'), ('belum-ada'), ('kosong'), ('test'), ('testing'),
        ('dummy'), ('xxx'), ('xxxx'), ('0000'), ('00000'), ('abc'), ('abcd'),
        ('asdf'), ('qwerty'), ('123'), ('1234'), ('12345'), ('123456'), ('anonim')
    ) v_em_loc(val) ON v_em_loc.val = t.local_part
    LEFT JOIN (VALUES
        ('test.com', 'DUMMY'), ('dummy.com', 'DUMMY'), ('example.com', 'DUMMY'),
        ('noemail.com', 'DUMMY'), ('none.com', 'DUMMY'), ('na.com', 'DUMMY'),
        ('xxx.com', 'DUMMY'), ('a.com', 'DUMMY'), ('b.c', 'DUMMY'), ('abc.com', 'DUMMY'), ('xyz.com', 'DUMMY'),
        ('co.id', 'SLD'), ('or.id', 'SLD'), ('ac.id', 'SLD'), ('go.id', 'SLD'), ('net.id', 'SLD'),
        ('web.id', 'SLD'), ('sch.id', 'SLD'), ('biz.id', 'SLD'), ('my.id', 'SLD'), ('com.sg', 'SLD'), ('co.uk', 'SLD'),
        ('gamil.com', 'TYPO'), ('gmial.com', 'TYPO'), ('gmal.com', 'TYPO'), ('gmaill.com', 'TYPO'),
        ('gnail.com', 'TYPO'), ('gimail.com', 'TYPO'), ('gmail.con', 'TYPO'), ('gmail.co', 'TYPO'),
        ('gmail.cm', 'TYPO'), ('gmail.cmo', 'TYPO'), ('gmail.om', 'TYPO'), ('gmail.cim', 'TYPO'),
        ('gmail.id', 'TYPO'), ('gmail.co.id', 'TYPO'), ('yaho.com', 'TYPO'), ('yahooo.com', 'TYPO'),
        ('yhoo.com', 'TYPO'), ('yahho.com', 'TYPO'), ('yahoo.con', 'TYPO'), ('yahoo.co', 'TYPO'),
        ('yahoo.cm', 'TYPO'), ('yaho.co.id', 'TYPO'), ('yahoo.co.i', 'TYPO'), ('ymail.con', 'TYPO'),
        ('hotmial.com', 'TYPO'), ('hotmal.com', 'TYPO'), ('hotmail.con', 'TYPO'), ('hotmail.co', 'TYPO'),
        ('outlok.com', 'TYPO'), ('outlook.con', 'TYPO'), ('icloud.con', 'TYPO'), ('iclud.com', 'TYPO'),
        ('mailinator.com', 'DISP'), ('yopmail.com', 'DISP'), ('guerrillamail.com', 'DISP'),
        ('10minutemail.com', 'DISP'), ('tempmail.com', 'DISP'), ('temp-mail.org', 'DISP'),
        ('throwaway.email', 'DISP'), ('sharklasers.com', 'DISP'), ('trashmail.com', 'DISP'),
        ('dispostable.com', 'DISP'), ('getnada.com', 'DISP'), ('maildrop.cc', 'DISP')
    ) v_em_dom(val, cat) ON v_em_dom.val = t.domain_part
    GROUP BY t.cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 3: KTP (NIK) — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        t.cif_clean,
        MAX(CASE
            WHEN t.ktp_trim IS NULL                                             THEN '1|01. NULL'
            WHEN t.ktp_trim = ''                                                THEN '1|02. BLANK / SPASI'
            WHEN t.ktp_s = ''                                                   THEN '2|05. INVALID - DUMMY / PLACEHOLDER'
            WHEN LEFT(t.ktp_s, 1) = '0' AND t.ktp_s NOT LIKE '%[^0]%'           THEN '2|03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(t.ktp_s) >= 2 AND LEFT(t.ktp_s, 1) = RIGHT(t.ktp_s, 1)
                 AND REPLACE(t.ktp_s, LEFT(t.ktp_s, 1), '') = ''                THEN '2|04. INVALID - ANGKA BERULANG (1111.../9999...)'
            WHEN UPPER(t.ktp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                 OR t.ktp_s IN ('1234567890123456', '0123456789012345', '9876543210987654')
                                                                                THEN '2|05. INVALID - DUMMY / PLACEHOLDER'
            WHEN t.ktp_trim LIKE '%[0-9][Ee][+-][0-9]%'                         THEN '2|06. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN t.ktp_s LIKE '%[^0-9]%'                                        THEN '2|07. INVALID - MENGANDUNG HURUF / SIMBOL LAIN'
            WHEN LEN(t.ktp_s) < 16                                              THEN '2|08. INVALID - KURANG DARI 16 DIGIT'
            WHEN LEN(t.ktp_s) > 16                                              THEN '2|09. INVALID - LEBIH DARI 16 DIGIT'
            WHEN v_prov.val IS NULL
                 OR SUBSTRING(t.ktp_s, 3, 2) = '00' OR SUBSTRING(t.ktp_s, 5, 2) = '00'
                 OR NOT ((t.nik_dd BETWEEN 1 AND 31) OR (t.nik_dd BETWEEN 41 AND 71))
                 OR NOT (t.nik_mm BETWEEN 1 AND 12)
                 OR (t.nik_mm IN (4, 6, 9, 11) AND (CASE WHEN t.nik_dd > 40 THEN t.nik_dd - 40 ELSE t.nik_dd END) > 30)
                 OR (t.nik_mm = 2 AND (CASE WHEN t.nik_dd > 40 THEN t.nik_dd - 40 ELSE t.nik_dd END) > 29)
                 OR (t.nik_mm = 2 AND (CASE WHEN t.nik_dd > 40 THEN t.nik_dd - 40 ELSE t.nik_dd END) = 29 AND (t.nik_yy % 4) <> 0)
                 OR RIGHT(t.ktp_s, 4) = '0000'                                  THEN '3|10. SUSPECT - 16 DIGIT STRUKTUR NIK TIDAK VALID (provinsi/kalender/seq 0000)'
            WHEN t.ktp_trim <> t.ktp_s                                          THEN '3|11. PERLU CLEANUP - 16 DIGIT VALID TAPI ADA SPASI/TITIK/STRIP'
            ELSE                                                                     '4|12. VALID - 16 DIGIT NUMERIC & STRUKTUR NIK WAJAR'
        END) AS best_code
    FROM (
        SELECT
            cif_clean, ktp_trim, ktp_s,
            CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 7, 2) AS INT) END  AS nik_dd,
            CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 9, 2) AS INT) END  AS nik_mm,
            CASE WHEN LEN(ktp_s) = 16 AND ktp_s NOT LIKE '%[^0-9]%' THEN TRY_CAST(SUBSTRING(ktp_s, 11, 2) AS INT) END AS nik_yy
        FROM (
            SELECT
                LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))              AS cif_clean,
                LTRIM(RTRIM(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))              AS ktp_trim,
                REPLACE(TRANSLATE(ktp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '') AS ktp_s
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
            WHERE cif IS NOT NULL
        ) t1
        WHERE cif_clean <> ''
    ) t
    LEFT JOIN (VALUES
        ('11'),('12'),('13'),('14'),('15'),('16'),('17'),('18'),('19'),('21'),
        ('31'),('32'),('33'),('34'),('35'),('36'),('51'),('52'),('53'),
        ('61'),('62'),('63'),('64'),('65'),('71'),('72'),('73'),('74'),('75'),('76'),
        ('81'),('82'),('91'),('92'),('93'),('94'),('95'),('96')
    ) v_prov(val) ON v_prov.val = LEFT(t.ktp_s, 2)
    GROUP BY t.cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 4: NPWP — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        cif_clean,
        MAX(CASE
            WHEN npwp_trim IS NULL                                              THEN '1|01. NULL'
            WHEN npwp_trim = ''                                                 THEN '1|02. BLANK / SPASI'
            WHEN npwp_s = ''                                                    THEN '2|05. INVALID - DUMMY / PLACEHOLDER'
            WHEN LEFT(npwp_s, 1) = '0' AND npwp_s NOT LIKE '%[^0]%'             THEN '2|03. INVALID - HANYA NOL (00000 / 00.000.000.0-000.000)'
            WHEN LEN(npwp_s) >= 2 AND LEFT(npwp_s, 1) = RIGHT(npwp_s, 1)
                 AND REPLACE(npwp_s, LEFT(npwp_s, 1), '') = ''                  THEN '2|04. INVALID - ANGKA BERULANG (1111.../9999...)'
            WHEN UPPER(npwp_trim) IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO NPWP', 'TIDAK PUNYA', 'KOSONG', 'XXX', 'DUMMY')
                 OR npwp_s IN ('123456789012345', '012345678901234', '987654321098765', '1234567890123456')
                                                                                THEN '2|05. INVALID - DUMMY / PLACEHOLDER'
            WHEN npwp_trim LIKE '%[0-9][Ee][+-][0-9]%'                          THEN '2|06. INVALID - NOTASI ILMIAH EXCEL (E+)'
            WHEN npwp_s LIKE '%[^0-9]%'                                         THEN '2|07. INVALID - MENGANDUNG HURUF / SIMBOL LAIN'
            WHEN LEN(npwp_s) = 15
                 AND (LEFT(npwp_s, 2) = '00' OR SUBSTRING(npwp_s, 3, 6) = '000000' OR SUBSTRING(npwp_s, 10, 3) = '000')
                                                                                THEN '3|08. SUSPECT - 15 DIGIT STRUKTUR DUMMY (awal 00 / reg 000000 / KPP 000)'
            WHEN LEN(npwp_s) = 15 AND LEFT(npwp_s, 2) IN ('01', '02', '03')     THEN '3|09. SUSPECT - 15 DIGIT PREFIX WP BADAN (01/02/03) DI DATA INDIVIDU'
            WHEN LEN(npwp_s) = 15 AND npwp_trim = npwp_s                        THEN '4|10. VALID - 15 DIGIT (FORMAT LAMA - POLOS)'
            WHEN LEN(npwp_s) = 15 AND npwp_trim <> npwp_s                       THEN '4|11. VALID - 15 DIGIT (FORMAT LAMA - DENGAN TITIK/STRIP)'
            WHEN LEN(npwp_s) = 16                                               THEN '3|12. INFO - 16 DIGIT NUMERIC (FORMAT BARU / NIK)'
            ELSE                                                                     '2|13. INVALID - PANJANG BUKAN 15/16 DIGIT'
        END) AS best_code
    FROM (
        SELECT
            LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))               AS cif_clean,
            LTRIM(RTRIM(TRANSLATE(npwp, CHAR(9) + CHAR(10) + CHAR(13), '   ')))              AS npwp_trim,
            REPLACE(TRANSLATE(npwp, CHAR(9) + CHAR(10) + CHAR(13) + '-.', '     '), ' ', '') AS npwp_s
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL
    ) t
    WHERE cif_clean <> ''
    GROUP BY cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 5: SID — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        cif_clean,
        MAX(CASE
            WHEN sid_clean IS NULL                                              THEN '1|01. NULL'
            WHEN sid_clean = ''                                                 THEN '1|02. BLANK / SPASI'
            WHEN LEFT(sid_clean, 1) = '0' AND sid_clean NOT LIKE '%[^0]%'       THEN '2|03. INVALID - HANYA NOL (0 / 00000...)'
            WHEN LEN(sid_clean) >= 2 AND LEFT(sid_clean, 1) = RIGHT(sid_clean, 1)
                 AND REPLACE(sid_clean, LEFT(sid_clean, 1), '') = ''            THEN '2|04. INVALID - KARAKTER BERULANG (1111.../AAAA...)'
            WHEN sid_clean IN ('-', '.', 'NA', 'N/A', 'NONE', 'NULL', 'TIDAK ADA', 'BELUM ADA', 'NO SID', 'KOSONG', 'XXX', 'DUMMY', 'TEST')
                                                                                THEN '2|05. INVALID - DUMMY / PLACEHOLDER'
            WHEN sid_clean LIKE '%[^A-Z0-9]%'                                   THEN '2|06. INVALID - MENGANDUNG SPASI / SIMBOL'
            WHEN LEN(sid_clean) <> 15                                           THEN '2|07. INVALID - PANJANG BUKAN 15 KARAKTER'
            WHEN sid_dd IS NULL                                                 THEN '3|13. PERLU CEK - 15 KARAKTER ALFANUMERIK (POLA LAIN)'
            WHEN SUBSTRING(sid_clean, 4, 1) = RIGHT(sid_clean, 1)
                 AND REPLACE(SUBSTRING(sid_clean, 4, 12), SUBSTRING(sid_clean, 4, 1), '') = ''
                                                                                THEN '2|08. INVALID - PREFIX + ANGKA BERULANG/NOL (mis. IDD000000000000)'
            WHEN LEFT(sid_clean, 2) IN ('CP', 'MF', 'IB', 'IF', 'SC', 'IS', 'PF', 'FD', 'OT')
                 AND SUBSTRING(sid_clean, 3, 1) IN ('D', 'F')                   THEN '3|09. SUSPECT - PREFIX SID NON-INDIVIDU (CP/MF/IB/IF/SC/dll)'
            WHEN LEFT(sid_clean, 3) NOT IN ('IDD', 'IDF')                       THEN '2|10. INVALID - PREFIX SID TIDAK DIKENAL (BUKAN IDD/IDF)'
            WHEN NOT (sid_dd BETWEEN 1 AND 31) OR NOT (sid_mm BETWEEN 1 AND 12)
                 OR (sid_mm IN (4, 6, 9, 11) AND sid_dd > 30)
                 OR (sid_mm = 2 AND sid_dd > 29)                                THEN '3|11. SUSPECT - IDD/IDF TAPI DDMM POSISI 4-7 TIDAK VALID'
            ELSE                                                                     '4|12. VALID - SID KSEI INDIVIDU (IDD/IDF + DDMM + 8 DIGIT)'
        END) AS best_code
    FROM (
        SELECT
            cif_clean, sid_clean,
            CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 THEN TRY_CAST(SUBSTRING(sid_clean, 4, 2) AS INT) END AS sid_dd,
            CASE WHEN LEN(sid_clean) = 15 AND sid_clean LIKE '[A-Z][A-Z][A-Z][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                 THEN TRY_CAST(SUBSTRING(sid_clean, 6, 2) AS INT) END AS sid_mm
        FROM (
            SELECT
                LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))          AS cif_clean,
                UPPER(LTRIM(RTRIM(TRANSLATE(sid, CHAR(9) + CHAR(10) + CHAR(13), '   '))))   AS sid_clean
            FROM dbo.NAMA_TABEL WITH (NOLOCK)
            WHERE cif IS NOT NULL
        ) t1
        WHERE cif_clean <> ''
    ) t
    GROUP BY cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 6: BIRTHDATE — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        cif_clean,
        MAX(CASE
            WHEN birthdate IS NULL                                                          THEN '1|01. NULL'
            WHEN birthdate > CAST(GETDATE() AS DATE)                                        THEN '2|02. INVALID - TANGGAL MASA DEPAN (> HARI INI)'
            WHEN birthdate < '1900-01-01'                                                   THEN '2|03. INVALID - TERLALU TUA (< 1900-01-01)'
            WHEN birthdate IN ('1900-01-01', '1900-01-02', '1901-01-01', '1970-01-01', '1999-12-31', '2000-01-01')
                                                                                            THEN '3|04. SUSPECT - TANGGAL DEFAULT/PLACEHOLDER'
            WHEN umur > 100                                                                 THEN '3|05. SUSPECT - UMUR > 100 TAHUN'
            WHEN umur < 17                                                                  THEN '3|06. SUSPECT - DI BAWAH 17 TAHUN'
            ELSE                                                                                 '4|07. VALID (UMUR 17 - 100 TAHUN)'
        END) AS best_code
    FROM (
        SELECT
            LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS cif_clean,
            birthdate,
            CASE
                WHEN birthdate IS NULL THEN NULL
                ELSE (CONVERT(INT, CONVERT(CHAR(8), GETDATE(), 112))
                    - CONVERT(INT, CONVERT(CHAR(8), birthdate, 112))) / 10000
            END AS umur
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL
    ) t
    WHERE cif_clean <> ''
    GROUP BY cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 7: SEX — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        cif_clean,
        MAX(CASE
            WHEN sex IS NULL                                                    THEN '1|01. NULL'
            WHEN LTRIM(RTRIM(sex)) = ''                                         THEN '1|02. BLANK / SPASI'
            WHEN sex COLLATE Latin1_General_BIN2 = 'M'                          THEN '4|05. VALID (M)'
            WHEN sex COLLATE Latin1_General_BIN2 = 'F'                          THEN '4|06. VALID (F)'
            WHEN UPPER(LTRIM(RTRIM(sex))) IN ('M', 'F')                         THEN '3|04. PERLU CLEANUP (lowercase / spasi)'
            ELSE                                                                     '2|03. INVALID (BUKAN M/F)'
        END) AS best_code
    FROM (
        SELECT
            LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS cif_clean,
            sex
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL
    ) t
    WHERE cif_clean <> ''
    GROUP BY cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 8: NAME — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        t.cif_clean,
        MAX(CASE
            WHEN t.nm_clean IS NULL                                             THEN '1|01. NULL'
            WHEN t.nm_clean = ''                                                THEN '1|02. BLANK / SPASI'
            WHEN t.nm_clean NOT LIKE '%[A-Z]%'                                  THEN '2|03. INVALID - TANPA HURUF (HANYA ANGKA/NOL/SIMBOL)'
            WHEN v_nm_dum.val IS NOT NULL
                 OR (LEN(t.nm_clean) >= 2 AND LEFT(t.nm_clean, 1) = RIGHT(t.nm_clean, 1) AND REPLACE(t.nm_clean, LEFT(t.nm_clean, 1), '') = '')
                                                                                THEN '2|04. INVALID - DUMMY / PLACEHOLDER / KEYBOARD MASH'
            WHEN LEN(t.nm_clean) <= 2                                           THEN '3|05. SUSPECT - TERLALU PENDEK (1-2 KARAKTER)'
            WHEN (' ' + t.nm_clean + ' ') LIKE '% PT %' OR (' ' + t.nm_clean + ' ') LIKE '% PT.%' OR (' ' + t.nm_clean + ' ') LIKE '%,PT %' OR (' ' + t.nm_clean + ' ') LIKE '% PT,%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% CV %' OR (' ' + t.nm_clean + ' ') LIKE '% CV.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% UD %' OR (' ' + t.nm_clean + ' ') LIKE '% UD.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PD %' OR (' ' + t.nm_clean + ' ') LIKE '% PD.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% TBK %' OR (' ' + t.nm_clean + ' ') LIKE '% TBK.%'
                 OR (' ' + t.nm_clean + ' ') LIKE '% FIRMA %' OR (' ' + t.nm_clean + ' ') LIKE '% PERUM %' OR (' ' + t.nm_clean + ' ') LIKE '% PERUSDA %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% YAYASAN %' OR (' ' + t.nm_clean + ' ') LIKE '% KOPERASI %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PERSERO %' OR (' ' + t.nm_clean + ' ') LIKE '% BANK %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% PEMKAB %' OR (' ' + t.nm_clean + ' ') LIKE '% PEMKOT %' OR (' ' + t.nm_clean + ' ') LIKE '% PEMPROV %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% DINAS %' OR (' ' + t.nm_clean + ' ') LIKE '% RUMAH SAKIT %' OR (' ' + t.nm_clean + ' ') LIKE '% UNIVERSITAS %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% DANA PENSIUN %' OR (' ' + t.nm_clean + ' ') LIKE '% REKSA DANA %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% LTD %' OR (' ' + t.nm_clean + ' ') LIKE '% PTE %' OR (' ' + t.nm_clean + ' ') LIKE '% CORP %'
                 OR (' ' + t.nm_clean + ' ') LIKE '% LLC %' OR (' ' + t.nm_clean + ' ') LIKE '% INC %' OR (' ' + t.nm_clean + ' ') LIKE '% GMBH %'
                                                                                THEN '3|06. SUSPECT - TERINDIKASI KORPORASI / INSTANSI'
            WHEN t.nm_clean LIKE '%[0-9]%'                                      THEN '3|07. SUSPECT - MENGANDUNG ANGKA'
            WHEN t.nm_clean LIKE '%[^A-Z0-9 .,''()/-]%'                         THEN '3|08. SUSPECT - MENGANDUNG SIMBOL ANEH (@/_/$/#/dll)'
            ELSE                                                                     '4|09. VALID - NAMA INDIVIDU WAJAR'
        END) AS best_code
    FROM (
        SELECT
            LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))          AS cif_clean,
            UPPER(LTRIM(RTRIM(TRANSLATE(name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))  AS nm_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL
    ) t
    LEFT JOIN (VALUES
        ('NA'), ('N/A'), ('NONE'), ('NULL'), ('UNKNOWN'), ('TIDAK ADA'), ('TIDAK DIKETAHUI'),
        ('BELUM ADA'), ('KOSONG'), ('TEST'), ('TESTING'), ('DUMMY'), ('XXX'), ('XXXX'),
        ('ANON'), ('ANONIM'), ('ANONYMOUS'), ('NO NAME'), ('NONAME'), ('TANPA NAMA'),
        ('NASABAH'), ('CUSTOMER'), ('CLIENT'), ('USER'), ('ADMIN'),
        ('BAPAK'), ('IBU'), ('TUAN'), ('NYONYA'), ('NONA'), ('MR'), ('MRS'), ('MISS'), ('MISTER'),
        ('ASDF'), ('ASDFG'), ('ASDFGH'), ('ASDFGHJKL'), ('QWERTY'), ('QWER'), ('ZXCV'), ('ABCD'), ('ABCDE')
    ) v_nm_dum(val) ON v_nm_dum.val = t.nm_clean
    WHERE t.cif_clean <> ''
    GROUP BY t.cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 9: MOTHER_NAME — LEVEL CIF (status_cif + sub_status_cif) + BALANCE
   ============================================================================ */
WITH per_cif AS (
    SELECT
        t.cif_clean,
        MAX(CASE
            WHEN t.mn_clean IS NULL                                             THEN '1|01. NULL'
            WHEN t.mn_clean = ''                                                THEN '1|02. BLANK / SPASI'
            WHEN t.mn_clean NOT LIKE '%[A-Z]%'                                  THEN '2|03. INVALID - TANPA HURUF (HANYA ANGKA/NOL/SIMBOL)'
            WHEN v_mn_dum.val IS NOT NULL
                 OR (LEN(t.mn_clean) >= 2 AND LEFT(t.mn_clean, 1) = RIGHT(t.mn_clean, 1) AND REPLACE(t.mn_clean, LEFT(t.mn_clean, 1), '') = '')
                                                                                THEN '2|04. INVALID - DUMMY / PLACEHOLDER (IBU/NA/XXX/dll)'
            WHEN LEN(t.mn_clean) <= 2                                           THEN '3|05. SUSPECT - TERLALU PENDEK (1-2 KARAKTER)'
            WHEN t.mn_clean LIKE '%[0-9]%'                                      THEN '3|06. SUSPECT - MENGANDUNG ANGKA'
            WHEN t.mn_clean LIKE '%[^A-Z0-9 .,''()/-]%'                         THEN '3|07. SUSPECT - MENGANDUNG SIMBOL ANEH (@/_/$/#/dll)'
            WHEN t.nm_clean IS NOT NULL AND t.nm_clean <> '' AND t.mn_clean = t.nm_clean
                                                                                THEN '3|08. SUSPECT - SAMA PERSIS DENGAN NAMA NASABAH'
            ELSE                                                                     '4|09. VALID - NAMA IBU WAJAR'
        END) AS best_code
    FROM (
        SELECT
            LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                 AS cif_clean,
            UPPER(LTRIM(RTRIM(TRANSLATE(name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))         AS nm_clean,
            UPPER(LTRIM(RTRIM(TRANSLATE(mother_name, CHAR(9) + CHAR(10) + CHAR(13), '   '))))  AS mn_clean
        FROM dbo.NAMA_TABEL WITH (NOLOCK)
        WHERE cif IS NOT NULL
    ) t
    LEFT JOIN (VALUES
        ('NA'), ('N/A'), ('NONE'), ('NULL'), ('UNKNOWN'), ('TIDAK ADA'), ('TIDAK DIKETAHUI'),
        ('BELUM ADA'), ('KOSONG'), ('TEST'), ('DUMMY'), ('XXX'), ('XXXX'),
        ('IBU'), ('MAMA'), ('MAMAH'), ('BUNDA'), ('ORANG TUA'), ('ALM'), ('ALMARHUMAH'),
        ('NY'), ('NYONYA'), ('MRS'), ('MOTHER'), ('MOM'),
        ('ASDF'), ('ASDFG'), ('ASDFGHJKL'), ('QWERTY'), ('QWER'), ('ZXCV'), ('ABCD')
    ) v_mn_dum(val) ON v_mn_dum.val = t.mn_clean
    WHERE t.cif_clean <> ''
    GROUP BY t.cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);


/* ============================================================================
   BAGIAN 10: ALAMAT (CFNA2-CFNA5) — KELAYAKAN KIRIM WELCOME PACK FISIK
              + VERIFIKASI KODE POS & WILAYAH KE t1_rep.p_CFPAR2
              Base CIF tetap dari dbo.NAMA_TABEL, LEFT JOIN dbo.NAMA_TABEL_ALAMAT,
              t1_rep.p_CFPAR2, & dbo.NAMA_TABEL_BALANCE. (Best-status wins per CIF)
   ============================================================================ */
WITH base_cif AS (
    SELECT DISTINCT
        LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) AS cif_clean
    FROM dbo.NAMA_TABEL WITH (NOLOCK)
    WHERE cif IS NOT NULL
      AND LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   '))) <> ''
),
-- Master kode pos & wilayah dari t1_rep.p_CFPAR2 (1 baris per CP2ZIP agar Hash Join O(1))
ref_raw AS (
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
),
ref_zip AS (
    SELECT zip5, MAX(dt2_core) AS dt2_core, MAX(ref_prv) AS ref_prv
    FROM ref_raw
    WHERE zip5 IS NOT NULL AND LEN(zip5) = 5 AND zip5 LIKE '[1-9][0-9][0-9][0-9][0-9]'
    GROUP BY zip5
),
-- Master 514 Kab/Kota + 38 Provinsi dari p_CFPAR2 (~550 baris -> Hash Join O(1) dengan 1-2 kata terakhir alamat)
ref_region AS (
    SELECT DISTINCT dt2_core AS reg_name FROM ref_raw WHERE dt2_core <> ''
    UNION
    SELECT DISTINCT ref_prv  AS reg_name FROM ref_raw WHERE ref_prv  <> ''
),
addr_reconstructed AS (
    SELECT
        cif_clean,
        full_addr,
        addr_sp,
        -- Ekstrak 1 kata & 2 kata terakhir (umumnya Kab/Kota atau Provinsi di alamat Indonesia)
        CASE
            WHEN CHARINDEX(' ', rev_trim) > 1
            THEN REVERSE(LEFT(rev_trim, CASE WHEN CHARINDEX(' ', rev_trim) > 1 THEN CHARINDEX(' ', rev_trim) - 1 ELSE 0 END))
            ELSE addr_trim_sp
        END AS last_1w,
        CASE
            WHEN CHARINDEX(' ', rev_trim) > 1
                 AND CHARINDEX(' ', rev_trim, CHARINDEX(' ', rev_trim) + 1) > 1
            THEN REVERSE(LEFT(rev_trim, CASE WHEN CHARINDEX(' ', rev_trim, CHARINDEX(' ', rev_trim) + 1) > 1 THEN CHARINDEX(' ', rev_trim, CHARINDEX(' ', rev_trim) + 1) - 1 ELSE 0 END))
            ELSE addr_trim_sp
        END AS last_2w,
        -- Ekstrak angka 5 digit paling kanan (bukan PO BOX) sebagai kandidat kode pos
        CASE
            WHEN PATINDEX('% [0-9][0-9][0-9][0-9][1-9] %', REVERSE(addr_sp)) > 0
                 AND addr_sp NOT LIKE '% PO BOX [1-9][0-9][0-9][0-9][0-9] %'
            THEN REVERSE(SUBSTRING(
                    REVERSE(addr_sp),
                    PATINDEX('% [0-9][0-9][0-9][0-9][1-9] %', REVERSE(addr_sp)) + 1,
                    5
                 ))
            ELSE ''
        END AS zip_cand
    FROM (
        SELECT
            cif_clean,
            full_addr,
            ' ' + addr_trim_sp + ' ' AS addr_sp,
            addr_trim_sp,
            REVERSE(addr_trim_sp)    AS rev_trim
        FROM (
            SELECT
                cif_clean,
                full_addr,
                LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(TRANSLATE(full_addr, ',./-();:', '        '), '  ', ' '), '  ', ' '), '  ', ' '))) AS addr_trim_sp
            FROM (
                SELECT
                    cif_clean,
                    -- Jika CFNA5 sudah berisi gabungan CFNA2-4, pakai CFNA5 saja agar tidak dobel; selain itu gabungkan CFNA2-5
                    CASE
                        WHEN c5 <> '' AND (
                            (c2 <> '' AND CHARINDEX(LEFT(REPLACE(c2, ' ', ''), 10), REPLACE(c5, ' ', '')) > 0)
                            OR (c2 = '' AND c3 <> '' AND CHARINDEX(LEFT(REPLACE(c3, ' ', ''), 10), REPLACE(c5, ' ', '')) > 0)
                        )
                        THEN c5
                        ELSE CONCAT_WS(' ', NULLIF(c2, ''), NULLIF(c3, ''), NULLIF(c4, ''), NULLIF(c5, ''))
                    END AS full_addr
                FROM (
                    SELECT
                        LTRIM(RTRIM(TRANSLATE(cif, CHAR(9) + CHAR(10) + CHAR(13), '   ')))                         AS cif_clean,
                        UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(CFNA2, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c2,
                        UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(CFNA3, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c3,
                        UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(CFNA4, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c4,
                        UPPER(LTRIM(RTRIM(TRANSLATE(COALESCE(CFNA5, ''), CHAR(9) + CHAR(10) + CHAR(13), '   ')))) AS c5
                    FROM dbo.NAMA_TABEL_ALAMAT WITH (NOLOCK)
                    WHERE cif IS NOT NULL
                ) raw_a
                WHERE cif_clean <> ''
            ) rebuilt
        ) norm_sp
    ) norm_a
),
addr_flags AS (
    SELECT
        a.cif_clean,
        a.full_addr,
        a.addr_sp,
        a.zip_cand,
        CASE WHEN z.zip5 IS NOT NULL THEN 1 ELSE 0 END AS is_zip_in_ref,
        CASE
            WHEN z.zip5 IS NOT NULL AND (
                (z.dt2_core <> '' AND CHARINDEX(' ' + z.dt2_core + ' ', a.addr_sp) > 0)
                OR (z.ref_prv <> '' AND CHARINDEX(' ' + z.ref_prv + ' ', a.addr_sp) > 0)
                OR (z.dt2_core = 'JAKARTA SELATAN'   AND a.addr_sp LIKE '% JAKSEL %')
                OR (z.dt2_core = 'JAKARTA PUSAT'     AND a.addr_sp LIKE '% JAKPUS %')
                OR (z.dt2_core = 'JAKARTA BARAT'     AND a.addr_sp LIKE '% JAKBAR %')
                OR (z.dt2_core = 'JAKARTA TIMUR'     AND a.addr_sp LIKE '% JAKTIM %')
                OR (z.dt2_core = 'JAKARTA UTARA'     AND a.addr_sp LIKE '% JAKUT %')
                OR (z.dt2_core = 'TANGERANG SELATAN' AND a.addr_sp LIKE '% TANGSEL %')
            ) THEN 1 ELSE 0
        END AS is_zip_region_match,
        -- 1. Indikasi detail jalan / perumahan / gedung / blok / RT-RW (wajib untuk pengiriman fisik)
        CASE WHEN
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
            OR a.full_addr LIKE '%RT[0-9]%' OR a.full_addr LIKE '%RW[0-9]%' OR a.full_addr LIKE '%NO[0-9]%'
            OR a.full_addr LIKE '%[0-9][0-9]/[0-9][0-9]%'
            THEN 1 ELSE 0
        END AS has_street_or_unit,
        -- 2. Indikasi nomor rumah / blok / unit / RT-RW (membedakan dari nama jalan kosong tanpa nomor)
        CASE WHEN
            a.addr_sp LIKE '% NO [0-9]%' OR a.addr_sp LIKE '% NO [A-Z][0-9]%'
            OR a.addr_sp LIKE '% BLOK [A-Z0-9]%' OR a.addr_sp LIKE '% BLK [A-Z0-9]%' OR a.addr_sp LIKE '% KAV [A-Z0-9]%'
            OR a.addr_sp LIKE '% RT [0-9]%' OR a.addr_sp LIKE '% RW [0-9]%'
            OR a.addr_sp LIKE '% LT [0-9]%' OR a.addr_sp LIKE '% LANTAI [0-9]%' OR a.addr_sp LIKE '% UNIT [A-Z0-9]%' OR a.addr_sp LIKE '% SUITE [A-Z0-9]%'
            OR a.full_addr LIKE '%RT[0-9]%' OR a.full_addr LIKE '%NO[0-9]%' OR a.full_addr LIKE '%[0-9]/[0-9]%'
            OR a.addr_sp LIKE '% [0-9] %' OR a.addr_sp LIKE '% [0-9][0-9] %' OR a.addr_sp LIKE '% [0-9][0-9][0-9] %'
            OR a.addr_sp LIKE '% [A-Z][0-9] %' OR a.addr_sp LIKE '% [A-Z][0-9][0-9] %'
            THEN 1 ELSE 0
        END AS has_house_or_unit_num,
        -- 3. Indikasi wilayah dari p_CFPAR2 (514 Kab/Kota + 38 Provinsi via last 1-2 kata) atau label KEL/KEC/KOTA
        CASE WHEN
            r1.reg_name IS NOT NULL OR r2.reg_name IS NOT NULL
            OR a.addr_sp LIKE '% KEL %' OR a.addr_sp LIKE '% KELURAHAN %' OR a.addr_sp LIKE '% DESA %' OR a.addr_sp LIKE '% DS %'
            OR a.addr_sp LIKE '% KEC %' OR a.addr_sp LIKE '% KECAMATAN %' OR a.addr_sp LIKE '% KCMTN %'
            OR a.addr_sp LIKE '% KL %' OR a.addr_sp LIKE '% KC %' OR a.addr_sp LIKE '% KAB %' OR a.addr_sp LIKE '% KABUPATEN %' OR a.addr_sp LIKE '% KOTA %'
            OR a.full_addr LIKE '%KELURAHAN%' OR a.full_addr LIKE '%KECAMATAN%' OR a.full_addr LIKE '%KEL.%' OR a.full_addr LIKE '%KEC.%'
            OR a.addr_sp LIKE '% JAKARTA %' OR a.addr_sp LIKE '% JKT %' OR a.addr_sp LIKE '% JAKSEL %' OR a.addr_sp LIKE '% JAKPUS %' OR a.addr_sp LIKE '% JAKBAR %' OR a.addr_sp LIKE '% JAKTIM %' OR a.addr_sp LIKE '% JAKUT %'
            OR a.addr_sp LIKE '% TANGSEL %' OR a.addr_sp LIKE '% JOGJA %' OR a.addr_sp LIKE '% SOLO %'
            OR a.addr_sp LIKE '% JABAR %' OR a.addr_sp LIKE '% JATENG %' OR a.addr_sp LIKE '% JATIM %'
            THEN 1 ELSE 0
        END AS has_region_hint
    FROM addr_reconstructed a
    LEFT JOIN ref_zip z     ON z.zip5      = a.zip_cand
    LEFT JOIN ref_region r1 ON r1.reg_name = a.last_1w
    LEFT JOIN ref_region r2 ON r2.reg_name = a.last_2w
),
addr_per_cif AS (
    SELECT
        bc.cif_clean,
        MAX(CASE
            WHEN a.cif_clean IS NULL                                            THEN '1|00. TIDAK ADA DATA DI TABEL ALAMAT'
            WHEN a.full_addr = ''                                               THEN '1|01. NULL / SEMUA CFNA2-5 KOSONG'
            WHEN a.full_addr NOT LIKE '%[A-Z]%'                                 THEN '2|01. INVALID - TANPA HURUF (HANYA ANGKA/NOL/SIMBOL)'
            WHEN v_addr_dum.val IS NOT NULL
                 OR (LEN(a.full_addr) >= 2 AND LEFT(a.full_addr, 1) = RIGHT(a.full_addr, 1) AND REPLACE(a.full_addr, LEFT(a.full_addr, 1), '') = '')
                 OR a.addr_sp LIKE '% SAMA DENGAN KTP %' OR a.addr_sp LIKE '% SESUAI KTP %' OR a.addr_sp LIKE '% TIDAK ADA ALAMAT %'
                                                                                THEN '2|02. INVALID - DUMMY / PLACEHOLDER (TIDAK ADA, SDA, SAMA DENGAN KTP, dll)'
            WHEN LEN(a.full_addr) < 10 OR CHARINDEX(' ', a.full_addr) = 0       THEN '2|03. INVALID - TERLALU PENDEK (< 10 KARAKTER ATAU 1 KATA, mis. "DEPOK")'
            WHEN a.addr_sp LIKE '% PO BOX %' OR a.addr_sp LIKE '% POBOX %' OR a.addr_sp LIKE '% KOTAK POS %'
                                                                                THEN '3|05. SUSPECT - ALAMAT PO BOX (cek kompatibilitas kurir)'
            WHEN a.addr_sp LIKE '% SINGAPORE %' OR a.addr_sp LIKE '% MALAYSIA %' OR a.addr_sp LIKE '% AUSTRALIA %'
                 OR a.addr_sp LIKE '% JAPAN %' OR a.addr_sp LIKE '% HONG KONG %' OR a.addr_sp LIKE '% HONGKONG %'
                 OR a.addr_sp LIKE '% UNITED STATES %' OR a.addr_sp LIKE '% USA %' OR a.addr_sp LIKE '% UNITED KINGDOM %'
                 OR a.addr_sp LIKE '% SYDNEY %' OR a.addr_sp LIKE '% MELBOURNE %' OR a.addr_sp LIKE '% TOKYO %'
                 OR a.addr_sp LIKE '% KUALA LUMPUR %' OR a.addr_sp LIKE '% LONDON %' OR a.addr_sp LIKE '% TAIWAN %'
                                                                                THEN '3|06. SUSPECT - TERINDIKASI ALAMAT LUAR NEGERI'
            WHEN a.has_street_or_unit = 0                                       THEN '2|04. INVALID - HANYA NAMA WILAYAH / TANPA DETAIL JALAN, PERUM, GEDUNG, ATAU RT-RW'
            WHEN a.has_house_or_unit_num = 0                                    THEN '3|07. SUSPECT - ADA JALAN/PERUM TAPI TANPA NOMOR RUMAH/BLOK/UNIT/RT-RW'
            WHEN a.zip_cand <> '' AND a.is_zip_in_ref = 0                       THEN '3|09. SUSPECT - KODE POS 5 DIGIT TIDAK TERDAFTAR DI p_CFPAR2'
            WHEN a.is_zip_in_ref = 0 AND a.has_region_hint = 0                  THEN '3|08. SUSPECT - ADA JALAN & NO/RT-RW TAPI TANPA KOTA/WILAYAH & KODE POS'
            WHEN a.is_zip_in_ref = 0 AND a.has_region_hint = 1                  THEN '4|10. VALID - LAYAK KIRIM TANPA KODE POS (JALAN + NO/RT-RW + WILAYAH)'
            WHEN a.is_zip_region_match = 0                                      THEN '4|11. VALID - KODE POS VALID p_CFPAR2 (JALAN + NO/RT-RW + KODE POS TERDAFTAR)'
            ELSE                                                                     '4|12. VALID - TERVERIFIKASI p_CFPAR2 (JALAN + NO/RT-RW + KODE POS & WILAYAH COCOK)'
        END) AS best_code
    FROM base_cif bc
    LEFT JOIN addr_flags a
        ON a.cif_clean = bc.cif_clean
    LEFT JOIN (VALUES
        ('-'), ('.'), ('NA'), ('N/A'), ('NONE'), ('NULL'), ('UNKNOWN'), ('TIDAK ADA'),
        ('TIDAK DIKETAHUI'), ('BELUM ADA'), ('KOSONG'), ('SDA'), ('SAMA'), ('SAMA DENGAN KTP'),
        ('TEST'), ('TESTING'), ('TEST ALAMAT'), ('DUMMY'), ('XXX'), ('XXXX'), ('INDONESIA')
    ) v_addr_dum(val) ON v_addr_dum.val = a.full_addr
    GROUP BY bc.cif_clean
),
joined AS (
    SELECT
        c.best_code,
        CAST(COALESCE(b.saving_bal_idr, 0) AS DECIMAL(38, 2)) AS saving_bal,
        CAST(COALESCE(b.ca_bal_idr, 0)     AS DECIMAL(38, 2)) AS ca_bal,
        CAST(COALESCE(b.td_bal_idr, 0)     AS DECIMAL(38, 2)) AS td_bal,
        CAST(COALESCE(b.bond_bal_idr, 0)   AS DECIMAL(38, 2)) AS bond_bal,
        CAST(COALESCE(b.casatd_bal_idr, 0) AS DECIMAL(38, 2)) AS total_bal
    FROM addr_per_cif c
    LEFT JOIN dbo.NAMA_TABEL_BALANCE b WITH (NOLOCK) ON b.cif = c.cif_clean
)
SELECT
    CASE LEFT(best_code, 1)
        WHEN '4' THEN '4. VALID'
        WHEN '3' THEN '3. SUSPECT / PERLU CLEANUP'
        WHEN '2' THEN '2. INVALID'
        ELSE          '1. NULL / BLANK'
    END                                                                                 AS status_cif,
    SUBSTRING(best_code, 3, 200)                                                        AS sub_status_cif,
    COUNT(*)                                                                            AS jumlah_cif,
    CAST(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0) AS DECIMAL(6, 2))          AS pct_cif,
    SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END)                                      AS cif_bal_0,
    CAST(100.0 * SUM(CASE WHEN total_bal = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) AS DECIMAL(6, 2)) AS pct_bal_0_dlm_status,
    SUM(CASE WHEN total_bal > 0 THEN 1 ELSE 0 END)                                      AS cif_bal_gt_0,
    SUM(CASE WHEN total_bal < 0 THEN 1 ELSE 0 END)                                      AS cif_bal_lt_0,
    SUM(saving_bal)                                                                     AS total_saving_idr,
    SUM(ca_bal)                                                                         AS total_ca_idr,
    SUM(td_bal)                                                                         AS total_td_idr,
    SUM(bond_bal)                                                                       AS total_bond_idr,
    SUM(total_bal)                                                                      AS total_casatd_idr,
    CAST(100.0 * SUM(total_bal) / NULLIF(SUM(SUM(total_bal)) OVER (), 0) AS DECIMAL(6, 2)) AS pct_total_casatd
FROM joined
GROUP BY best_code
ORDER BY LEFT(best_code, 1) DESC, SUBSTRING(best_code, 3, 200);
