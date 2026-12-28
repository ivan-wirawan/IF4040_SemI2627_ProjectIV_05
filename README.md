# IF4040 Project IV: Basis Data Temporal

Basis data temporal satu dimensi (_valid time_) untuk riwayat kepegawaian, menggunakan **PostgreSQL 18** dengan _dataset_ [datacharmer/test_db](https://github.com/datacharmer/test_db) (CC BY-SA 3.0).

## Struktur

```text
IF4040_SemI2627_ProjectIV_05/
├── data/                              CSV hasil preprocessing
├── scripts/
│   └── preprocessing.py               Transformasi dump sumber menjadi CSV
├── sql/
│   ├── 01_schema.sql                  Tabel, temporal constraint, dan indeks
│   ├── 02_seed_data.sql               Impor CSV
│   ├── 03_temporal_dml.sql            Temporal insert, update, delete
│   ├── 04_allen_relationships.sql     13 relasi interval Allen
│   ├── 05_temporal_projection.sql     Temporal projection
│   ├── 06_temporal_selection.sql      Temporal selection
│   ├── 07_temporal_union.sql          Temporal union
│   ├── 08_temporal_difference.sql     Temporal set difference
│   ├── 09_temporal_join.sql           Temporal join
│   ├── 10_temporal_timeslice.sql      Timeslice
│   └── 11_temporal_coalesce.sql       Coalesce
└── tests/                             Pengujian fungsi
```

## Cara menjalankan

Jalankan dari _root_ repositori.

### 1. Jalankan PostgreSQL

```sh
docker run -d --name if4040_pg -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=if4040_temporal -v "$PWD":/repo:z -w /repo postgres:18
```

### 2. Buka psql

```sh
docker exec -it if4040_pg psql -U postgres -d if4040_temporal
```

### 3. Pasang skema, data, dan fungsi

```psql
\i sql/01_schema.sql
\i sql/02_seed_data.sql
\i sql/03_temporal_dml.sql
\i sql/04_allen_relationships.sql
\i sql/05_temporal_projection.sql
\i sql/06_temporal_selection.sql
\i sql/07_temporal_union.sql
\i sql/08_temporal_difference.sql
\i sql/09_temporal_join.sql
\i sql/10_temporal_timeslice.sql
\i sql/11_temporal_coalesce.sql
```

## Membuat ulang CSV

Requirement: Python 3.11+.

```sh
git clone https://github.com/datacharmer/test_db.git data/test_db
git -C data/test_db checkout 56a76a99ec409d70764319a97fa426f7ecaa1ffe
python scripts/preprocessing.py --source data/test_db --output data
```
