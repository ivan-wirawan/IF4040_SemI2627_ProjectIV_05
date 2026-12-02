# IF4040 Project IV — Anggota 1

Studi kasus: riwayat kepegawaian **Employees / datacharmer test_db**, menggunakan **PostgreSQL 18+** dan satu dimensi **valid time**. Implementasi memakai seluruh dataset yang disediakan di `data/test_db`.

| Berkas | Isi |
| --- | --- |
| `01_schema.sql` | Enam tabel, PK/FK, validasi tanggal, temporal keys, temporal FK, indeks |
| `02_seed_data.sql` | Impor CSV lokal dalam satu transaksi melalui `psql` |
| `preprocessing.py` | Parser dump, pemeriksaan integritas, normalisasi batas interval, ekspor CSV |
| `data/*.csv` | Data bersih; gaji dibagi menjadi tiga CSV |
| `data/rejected_rows.csv` | Jejak audit 260 interval kosong, termasuk lokasi baris asal |

## Menjalankan

Prasyarat: Python **3.11+** (standard library saja), PostgreSQL **18+**, client `psql` dan `createdb`, serta extension bawaan distribusi `btree_gist`. Role yang digunakan harus dapat membuat schema dan memasang extension tersebut. Tambahkan direktori `bin` PostgreSQL ke PATH jika belum tersedia. Di PowerShell, misalnya:

```powershell
$env:Path = "C:\Program Files\PostgreSQL\18\bin;$env:Path"
```

Jalankan dari **root repositori**. Jika menyiapkan salinan baru tanpa dataset mentah:

```console
git clone https://github.com/datacharmer/test_db.git data/test_db
git -C data/test_db checkout 56a76a99ec409d70764319a97fa426f7ecaa1ffe
```

Kemudian:

```console
python preprocessing.py
createdb -U postgres if4040_project05
psql -X -U postgres -d if4040_project05 -f 01_schema.sql
psql -X -U postgres -d if4040_project05 -f 02_seed_data.sql
```

Sesuaikan user, host, port, dan autentikasi dengan instalasi masing-masing. PostgreSQL 17 atau lebih lama tidak mendukung sintaks temporal keys/FK yang dipakai. File SQL berisi perintah `psql` seperti `\copy`; jalankan menggunakan `psql`, bukan seluruh file melalui SQL editor pgAdmin.

CSV hasil preprocessing telah disertakan sehingga impor bisa langsung dimulai tanpa memproses dump lagi. Opsi direktori tersedia: `python preprocessing.py --source data/test_db --output data`. Jalur CSV dalam seed tetap relatif terhadap working directory root repositori.

Schema disimpan dalam namespace `employees_temporal`. Untuk query anggota lain:

```sql
SET search_path = employees_temporal, public;
SELECT emp_no, salary, valid_period
FROM salaries
WHERE emp_no = 10001 AND valid_period @> DATE '2000-01-01';
```

`01_schema.sql` memerlukan schema baru dan `02_seed_data.sql` memerlukan tabel kosong. Pengulangan sengaja ditolak agar data hasil pekerjaan anggota lain tidak terhapus/tertindih. Untuk mencoba impor ulang, buat database terpisah. Tidak ada perintah penghapusan database dalam deliverable. Impor dapat memakan beberapa menit karena seluruh temporal constraints tetap aktif.

## Jumlah hasil

| Tabel | Sumber | Bersih | Interval kosong dikarantina |
| --- | ---: | ---: | ---: |
| employees | 300.024 | 300.024 | 0 |
| departments | 9 | 9 | 0 |
| dept_emp | 331.603 | 331.552 | 51 |
| dept_manager | 24 | 24 | 0 |
| titles | 443.308 | 443.277 | 31 |
| salaries | 2.844.047 | 2.843.869 | 178 |

Dataset ini sintetis. Batas akhir kosong berarti terbuka pada **snapshot sumber**, bukan bukti bahwa pegawai masih bekerja pada tanggal sekarang. Gaji disimpan sesuai nilai integer sumber tanpa mengasumsikan mata uang atau frekuensi pembayaran.


