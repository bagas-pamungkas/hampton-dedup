/* ============================================================================
   VALIDASI FORMAT ALAMAT MURNI -> #addr_base (DARI #addr_norm)
   ============================================================================
   - Output : SELECT cif, full_addr, addr_sp, base_flag INTO #addr_base FROM #addr_norm
   - Skema  : 0 = NULL / KOSONG, 1 = INVALID (bukan format alamat), 2 = VALID
   - Prinsip: High-precision invalid (yang masuk 1 benar-benar bukan format alamat;
              tanpa referensi p_CFPAR2, 1x flat scan tanpa JOIN / CROSS APPLY).
   ============================================================================ */

DROP TABLE IF EXISTS #addr_base;

SELECT
    cif,
    full_addr,
    addr_sp,
    CASE
        -- [0] NULL / KOSONG
        WHEN full_addr IS NULL OR full_addr = '' OR LTRIM(RTRIM(full_addr)) = ''    THEN 0

        -- [1A] PASTI BUKAN ALAMAT (berlaku di semua panjang, termasuk jika > 40 karakter):
        -- 1. Tanpa huruf sama sekali (hanya kode pos / angka / telepon / simbol) atau 1 karakter diulang (XXXX, ----, 0000)
        WHEN full_addr NOT LIKE '%[A-Z]%'
             OR (LEN(full_addr) >= 2 AND LEFT(full_addr, 1) = RIGHT(full_addr, 1) AND REPLACE(full_addr, LEFT(full_addr, 1), '') = '')
                                                                                    THEN 1
        -- 2. Tidak punya minimal 1 kata huruf murni >= 3 huruf (misal: "2C11JE0789 N 20141109"), atau hanya 1 kata saja ("DEPOK", "INDONESIA")
        WHEN NOT (
                 addr_sp LIKE '% [A-Z][A-Z][A-Z] %'
                 OR addr_sp LIKE '% [A-Z][A-Z][A-Z][A-Z] %'
                 OR addr_sp LIKE '% [A-Z][A-Z][A-Z][A-Z][A-Z]%'
             )
             OR CHARINDEX(' ', LTRIM(RTRIM(addr_sp))) = 0                           THEN 1
        -- 3. Alamat email / website nyasar ke kolom alamat (tanpa penanda jalan/gedung)
        WHEN (
                 (CHARINDEX('@', full_addr) > 1 AND full_addr LIKE '%[A-Z0-9._+-]@[A-Z0-9.-]%.[A-Z][A-Z]%')
                 OR addr_sp LIKE '% GMAIL COM %' OR addr_sp LIKE '% YAHOO COM %' OR addr_sp LIKE '% YAHOO CO ID %'
                 OR addr_sp LIKE '% HOTMAIL COM %' OR addr_sp LIKE '% OUTLOOK COM %' OR addr_sp LIKE '% ICLOUD COM %'
                 OR addr_sp LIKE '% YMAIL COM %' OR addr_sp LIKE '% EMAIL COM %'
                 OR full_addr LIKE 'WWW.%' OR full_addr LIKE 'HTTP://%' OR full_addr LIKE 'HTTPS://%'
             )
             AND addr_sp NOT LIKE '% JL %' AND addr_sp NOT LIKE '% JLN %' AND addr_sp NOT LIKE '% JALAN %'
             AND addr_sp NOT LIKE '% GEDUNG %' AND addr_sp NOT LIKE '% WISMA %' AND addr_sp NOT LIKE '% BLOK %'
                                                                                    THEN 1
        -- 4. Catatan FATCA / compliance / operasional bank / dummy / nomor HP-KTP-rekening
        WHEN addr_sp LIKE '% FATCA %' OR addr_sp LIKE '% FATCA CRS %' OR addr_sp LIKE '% CRS FATCA %'
             OR addr_sp LIKE '% UNTUK KEPERLUAN %' OR addr_sp LIKE '% KEPERLUAN %' OR addr_sp LIKE '% FOR FATCA %'
             OR addr_sp LIKE '% SAMA DENGAN %' OR addr_sp LIKE '% SESUAI KTP %' OR addr_sp LIKE '% SESUAI ID %'
             OR addr_sp LIKE '% SESUAI PASPOR %' OR addr_sp LIKE '% IKUT KTP %' OR addr_sp LIKE '% LIHAT KTP %'
             OR addr_sp LIKE '% SAME AS %' OR addr_sp LIKE '% AS PER %' OR addr_sp LIKE '% REFER TO %'
             OR addr_sp LIKE '% TIDAK ADA %' OR addr_sp LIKE '% TIDAK DIKETAHUI %' OR addr_sp LIKE '% TIDAK JELAS %'
             OR addr_sp LIKE '% ALAMAT TIDAK %' OR addr_sp LIKE '% DATA TIDAK %'
             OR addr_sp LIKE '% BELUM ADA %' OR addr_sp LIKE '% BELUM DIISI %' OR addr_sp LIKE '% BELUM LENGKAP %'
             OR addr_sp LIKE '% ALAMAT KOSONG %' OR addr_sp LIKE '% DATA KOSONG %' OR addr_sp LIKE '% TANPA ALAMAT %'
             OR addr_sp LIKE '% NO ADDRESS %' OR addr_sp LIKE '% UNKNOWN ADDRESS %' OR addr_sp LIKE '% ADDRESS UNKNOWN %'
             OR addr_sp LIKE '% INVALID ADDRESS %'
             OR addr_sp LIKE '% HOLD MAIL %' OR addr_sp LIKE '% DO NOT MAIL %' OR addr_sp LIKE '% DO NOT SEND %'
             OR addr_sp LIKE '% JANGAN DIKIRIM %' OR addr_sp LIKE '% JANGAN KIRIM %'
             OR addr_sp LIKE '% SURAT KEMBALI %' OR addr_sp LIKE '% SURAT RETUR %' OR addr_sp LIKE '% RETURN TO SENDER %'
             OR addr_sp LIKE '% TEST ALAMAT %' OR addr_sp LIKE '% DUMMY %' OR addr_sp LIKE '% TESTING %'
             OR addr_sp LIKE '% NO HP %' OR addr_sp LIKE '% NO TELP %' OR addr_sp LIKE '% NO TLP %'
             OR addr_sp LIKE '% NO TELEPON %' OR addr_sp LIKE '% NO KTP %' OR addr_sp LIKE '% NO NIK %'
             OR addr_sp LIKE '% NO REK %' OR addr_sp LIKE '% NO REKENING %' OR addr_sp LIKE '% NO CIF %'
             OR addr_sp LIKE ' 08[0-9][0-9][0-9][0-9][0-9]%' OR addr_sp LIKE ' 628[0-9][0-9][0-9][0-9][0-9]%'
             OR LTRIM(RTRIM(addr_sp)) IN (
                 'NA', 'N A', 'NONE', 'NULL', 'NIL', 'NIHIL', 'KOSONG', 'BLANK', 'EMPTY',
                 'UNKNOWN', 'SDA', 'S D A', 'SAMA', 'TEST', 'CONTOH', 'SAMPLE', 'TBA', 'TBD',
                 'PO BOX', 'POBOX', 'KOTAK POS', 'IBU RUMAH TANGGA', 'KARYAWAN SWASTA', 'PEGAWAI SWASTA',
                 'PEGAWAI NEGERI SIPIL', 'WIRASWASTA', 'PELAJAR MAHASISWA', 'BELUM BEKERJA', 'TIDAK BEKERJA'
             )                                                                      THEN 1
        -- 5. Kode sistem/migrasi + tanggal YYYYMMDD (misal: "2C11JE0789 N 20141109") atau hanya label kode pos + angka
        WHEN (
                 addr_sp LIKE '% [A-Z0-9] 19[0-9][0-9][01][0-9][0-3][0-9] %'
                 OR addr_sp LIKE '% [A-Z0-9] 20[0-9][0-9][01][0-9][0-3][0-9] %'
                 OR addr_sp LIKE '% [0-9][A-Z][A-Z0-9][A-Z0-9][A-Z0-9][0-9]%'
                 OR LTRIM(RTRIM(TRANSLATE(addr_sp, '0123456789', '          '))) IN ('KODE POS', 'KODEPOS', 'ZIP', 'ZIP CODE', 'POS')
             )
             AND addr_sp NOT LIKE '% JL %' AND addr_sp NOT LIKE '% JLN %' AND addr_sp NOT LIKE '% JALAN %'
             AND addr_sp NOT LIKE '% BLOK %' AND addr_sp NOT LIKE '% RT %' AND addr_sp NOT LIKE '% GEDUNG %'
                                                                                    THEN 1
        -- 6. Kata / frasa diulang persis (misal: "INDONESIA INDONESIA", "SINGAPORE SINGAPORE", "SURABAYA INDONESIA SURABAYA INDONESIA")
        WHEN (
                 (LEN(LTRIM(RTRIM(addr_sp))) >= 3
                  AND LEN(LTRIM(RTRIM(addr_sp))) % 2 = 1
                  AND SUBSTRING(LTRIM(RTRIM(addr_sp)), (LEN(LTRIM(RTRIM(addr_sp))) + 1) / 2, 1) = ' '
                  AND LEFT(LTRIM(RTRIM(addr_sp)), CASE WHEN LEN(LTRIM(RTRIM(addr_sp))) >= 3 THEN (LEN(LTRIM(RTRIM(addr_sp))) - 1) / 2 ELSE 0 END)
                      = RIGHT(LTRIM(RTRIM(addr_sp)), CASE WHEN LEN(LTRIM(RTRIM(addr_sp))) >= 3 THEN (LEN(LTRIM(RTRIM(addr_sp))) - 1) / 2 ELSE 0 END))
                 OR (CHARINDEX(' ', addr_sp, 2) > 2
                     AND CHARINDEX(' ' + SUBSTRING(addr_sp, 2, CASE WHEN CHARINDEX(' ', addr_sp, 2) > 2 THEN CHARINDEX(' ', addr_sp, 2) - 2 ELSE 0 END) + ' ', addr_sp, CHARINDEX(' ', addr_sp, 2)) > 0
                     AND LTRIM(RTRIM(REPLACE(addr_sp, SUBSTRING(addr_sp, 2, CASE WHEN CHARINDEX(' ', addr_sp, 2) > 2 THEN CHARINDEX(' ', addr_sp, 2) - 2 ELSE 0 END), ''))) = '')
                 OR (CHARINDEX(' ', addr_sp, 2) > 1
                     AND CHARINDEX(' ', addr_sp, CHARINDEX(' ', addr_sp, 2) + 1) > 2
                     AND LEN(LTRIM(RTRIM(addr_sp))) > CHARINDEX(' ', addr_sp, CHARINDEX(' ', addr_sp, 2) + 1) - 2
                     AND LTRIM(RTRIM(REPLACE(addr_sp, SUBSTRING(addr_sp, 2, CASE WHEN CHARINDEX(' ', addr_sp, 2) > 1 AND CHARINDEX(' ', addr_sp, CHARINDEX(' ', addr_sp, 2) + 1) > 2 THEN CHARINDEX(' ', addr_sp, CHARINDEX(' ', addr_sp, 2) + 1) - 2 ELSE 0 END), ''))) = '')
             )                                                                      THEN 1
        -- 7. Placeholder jalan kosong seperti "JL. - RT 00/RW 00" atau "RT 00 RW 00"
        WHEN LTRIM(RTRIM(TRANSLATE(
                 REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(addr_sp, ' JL ', ' '), ' JLN ', ' '), ' JALAN ', ' '), ' RT ', ' '), ' RW ', ' '), ' NO ', ' '),
                 '0', ' '
             ))) = ''                                                               THEN 1

        -- [2A] ATURAN PANJANG: LEN(addr_sp) > 40 langsung VALID (2)
        WHEN LEN(addr_sp) > 40                                                      THEN 2

        -- [1B] KHUSUS LEN(addr_sp) <= 40: terlalu pendek atau Tempat/Tanggal Lahir (TTL) nyasar ke alamat
        WHEN LEN(addr_sp) < 10                                                      THEN 1
        WHEN (
                 addr_sp LIKE '% [0-3][0-9] [01][0-9] [12][90][0-9][0-9] %'
                 OR addr_sp LIKE '% [12][90][0-9][0-9] [01][0-9] [0-3][0-9] %'
                 OR addr_sp LIKE '% JANUARI [12][90][0-9][0-9]%'   OR addr_sp LIKE '% FEBRUARI [12][90][0-9][0-9]%'
                 OR addr_sp LIKE '% MARET [12][90][0-9][0-9]%'     OR addr_sp LIKE '% APRIL [12][90][0-9][0-9]%'
                 OR addr_sp LIKE '% MEI [12][90][0-9][0-9]%'       OR addr_sp LIKE '% JUNI [12][90][0-9][0-9]%'
                 OR addr_sp LIKE '% JULI [12][90][0-9][0-9]%'      OR addr_sp LIKE '% AGUSTUS [12][90][0-9][0-9]%'
                 OR addr_sp LIKE '% SEPTEMBER [12][90][0-9][0-9]%' OR addr_sp LIKE '% OKTOBER [12][90][0-9][0-9]%'
                 OR addr_sp LIKE '% NOVEMBER [12][90][0-9][0-9]%'  OR addr_sp LIKE '% DESEMBER [12][90][0-9][0-9]%'
             )
             AND addr_sp NOT LIKE '% JL %' AND addr_sp NOT LIKE '% JLN %' AND addr_sp NOT LIKE '% JALAN %'
             AND addr_sp NOT LIKE '% RT %' AND addr_sp NOT LIKE '% BLOK %'          THEN 1

        -- [2B] KHUSUS LEN(addr_sp) <= 40: FORMAT ALAMAT VALID -> 2
        -- 1. Punya penanda jalan / gang / road internasional (termasuk tanpa angka seperti "JL NAKULA I JAKARTA BARAT")
        WHEN addr_sp LIKE '% JL %' OR addr_sp LIKE '% JLN %' OR addr_sp LIKE '% JALAN %'
             OR addr_sp LIKE '% GG %' OR addr_sp LIKE '% GANG %' OR addr_sp LIKE '% LORONG %' OR addr_sp LIKE '% LRG %'
             OR addr_sp LIKE '% BYPASS %'
             OR addr_sp LIKE '% STREET %' OR (addr_sp LIKE '% ST %' AND addr_sp NOT LIKE ' ST %')
             OR addr_sp LIKE '% ROAD %' OR addr_sp LIKE '% RD %' OR addr_sp LIKE '% AVENUE %' OR addr_sp LIKE '% AVE %'
             OR addr_sp LIKE '% BOULEVARD %' OR addr_sp LIKE '% BLVD %' OR addr_sp LIKE '% DRIVE %' OR addr_sp LIKE '% DR %'
             OR addr_sp LIKE '% LANE %' OR addr_sp LIKE '% LN %' OR addr_sp LIKE '% WAY %' OR addr_sp LIKE '% TERRACE %'
             OR addr_sp LIKE '% CRESCENT %' OR addr_sp LIKE '% HIGHWAY %' OR addr_sp LIKE '% PERSIARAN %'
             OR addr_sp LIKE '% LEBUH %' OR addr_sp LIKE '% SOI %' OR addr_sp LIKE '% RUE %'
             OR addr_sp LIKE '% VIA %' OR addr_sp LIKE '% STRASSE %' OR addr_sp LIKE '% CHOME %'
                                                                                    THEN 2
        -- 2. Punya penanda perumahan / gedung / apartemen / kampung / dusun / desa+kec
        WHEN addr_sp LIKE '% PERUM %' OR addr_sp LIKE '% PERUMAHAN %'
             OR addr_sp LIKE '% KOMP %' OR addr_sp LIKE '% KOMPLEK %' OR addr_sp LIKE '% KOMPLEKS %'
             OR addr_sp LIKE '% CLUSTER %' OR addr_sp LIKE '% RESIDENCE %' OR addr_sp LIKE '% VILLA %' OR addr_sp LIKE '% VILA %'
             OR addr_sp LIKE '% GRIYA %' OR addr_sp LIKE '% GRAHA %' OR addr_sp LIKE '% REGENCY %' OR addr_sp LIKE '% ESTATE %'
             OR addr_sp LIKE '% GARDEN %' OR addr_sp LIKE '% GARDENS %' OR addr_sp LIKE '% PARK %'
             OR addr_sp LIKE '% APT %' OR addr_sp LIKE '% APARTEMEN %' OR addr_sp LIKE '% APARTEMENT %' OR addr_sp LIKE '% APARTMENT %'
             OR addr_sp LIKE '% CONDO %' OR addr_sp LIKE '% RUSUN %' OR addr_sp LIKE '% TOWER %' OR addr_sp LIKE '% TWR %'
             OR addr_sp LIKE '% MENARA %' OR addr_sp LIKE '% GEDUNG %' OR addr_sp LIKE '% GDG %' OR addr_sp LIKE '% WISMA %'
             OR addr_sp LIKE '% PLAZA %' OR addr_sp LIKE '% MALL %' OR addr_sp LIKE '% RUKO %' OR addr_sp LIKE '% RUKAN %'
             OR addr_sp LIKE '% KIOS %' OR addr_sp LIKE '% ASRAMA %' OR addr_sp LIKE '% MESS %' OR addr_sp LIKE '% PESANTREN %'
             OR addr_sp LIKE '% KAMPUS %' OR addr_sp LIKE '% BUILDING %' OR addr_sp LIKE '% BLDG %' OR addr_sp LIKE '% MANSION %'
             OR addr_sp LIKE '% KP %' OR addr_sp LIKE '% KMP %' OR addr_sp LIKE '% KAMPUNG %'
             OR addr_sp LIKE '% DUSUN %' OR addr_sp LIKE '% DSN %' OR addr_sp LIKE '% DUKUH %' OR addr_sp LIKE '% DK %'
             OR addr_sp LIKE '% BANJAR %' OR addr_sp LIKE '% GAMPONG %' OR addr_sp LIKE '% JORONG %' OR addr_sp LIKE '% NAGARI %'
             OR addr_sp LIKE '% LINGKUNGAN %' OR addr_sp LIKE '% LINK %'
             OR ((addr_sp LIKE '% DESA %' OR addr_sp LIKE '% DS %' OR addr_sp LIKE '% KEL %' OR addr_sp LIKE '% KELURAHAN %')
                 AND (addr_sp LIKE '% KEC %' OR addr_sp LIKE '% KECAMATAN %'))      THEN 2
        -- 3. Punya nomor rumah / blok / kavling / RT-RW / lantai / unit / PO BOX berangka (misal: "PROF HM YAMIN SH NO 30D 104 MEDAN 20234")
        WHEN (addr_sp LIKE '% NO [0-9A-Z]%' AND addr_sp NOT LIKE ' NO %')
             OR addr_sp LIKE '% NOMOR [0-9A-Z]%'
             OR addr_sp LIKE '% BLOK [0-9A-Z]%' OR addr_sp LIKE '% BLK [0-9A-Z]%' OR addr_sp LIKE '% BLOK[0-9]%'
             OR addr_sp LIKE '% KAV [0-9A-Z]%' OR addr_sp LIKE '% KAVLING %'
             OR addr_sp LIKE '% RT [0-9]%' OR addr_sp LIKE '% RW [0-9]%'
             OR addr_sp LIKE '% LT [0-9]%' OR addr_sp LIKE '% LANTAI [0-9]%' OR addr_sp LIKE '% FL [0-9]%' OR addr_sp LIKE '% FLOOR [0-9]%'
             OR addr_sp LIKE '% UNIT [0-9A-Z]%' OR addr_sp LIKE '% SUITE [0-9A-Z]%' OR addr_sp LIKE '% SEKTOR [0-9A-Z]%'
             OR addr_sp LIKE '% PO BOX [0-9]%' OR addr_sp LIKE '% KOTAK POS [0-9]%'
             OR full_addr LIKE '%RT[0-9]%' OR full_addr LIKE '%RW[0-9]%' OR full_addr LIKE '%NO[0-9]%'
             OR full_addr LIKE '%[0-9]/[0-9]%' OR full_addr LIKE '%#[0-9]%'         THEN 2
        -- 4. Jalan tanpa label "JL"/"NO" tapi ada >= 3 token, >= 2 kata huruf, & nomor rumah pendek (bukan cuma kode pos 5-6 digit)
        --    (misal: "DIPONEGORO 15 MEDAN 20152", "88 QUEENSWAY ADMIRALTY HONG KONG")
        WHEN CHARINDEX(' ', addr_sp, 2) > 1
             AND CHARINDEX(' ', addr_sp, CHARINDEX(' ', addr_sp, 2) + 1) > 2
             AND addr_sp LIKE '% [A-Z][A-Z][A-Z]% [A-Z][A-Z][A-Z]%'
             AND (
                 addr_sp LIKE '% [1-9] %'
                 OR addr_sp LIKE '% [1-9][0-9] %'
                 OR addr_sp LIKE '% [1-9][0-9][0-9] %'
                 OR addr_sp LIKE '% [1-9][A-Z] %'
                 OR addr_sp LIKE '% [1-9][0-9][A-Z] %'
                 OR addr_sp LIKE '% [1-9][0-9][0-9][A-Z] %'
                 OR addr_sp LIKE '% [A-Z][1-9] %'
                 OR addr_sp LIKE '% [A-Z][0-9][0-9] %'
             )                                                                      THEN 2

        -- [1C] Sisanya (hanya kota+negara seperti "SURABAYA INDONESIA", "ROME ITALY", hanya wilayah/kode pos, dll.) -> 1
        ELSE 1
    END AS base_flag
INTO #addr_base
FROM #addr_norm;
