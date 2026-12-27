# Результаты замеров TLD FrameTime 3.0 (Фаза 2C)

Стенд: AMD Ryzen 5 7535HS (6C/12T), NVIDIA GeForce RTX 4050 Laptop GPU, Windows, `1920x1080 D3D12 Forward+`, `Autosave 2026-12-27-1353`, 12 с езды. Все прогоны: `rc=0`, `paused=0`, `online_false=0`, **0 `SCRIPT ERROR`**.

## Одиночная игра (`_process` `ms/f`, Phase S, `Meter`)
Сравнение `sp_p2b_stock_meters` vs `sp_p2c_meters` (ванильный `tld_tyre_marks=true`):

| Скрипт | Stock `ms/f` (max) | 3.0 / Phase 2C `ms/f` (max) | Изменение |
|---|---|---|---|
| `tld_cacti.gd` (×10) | `5.471` (`23.07`) | `1.588` (`8.28`) | **−71.0% / −64.1%** |
| `tld_villages.gd` | `3.284` (`95.28`) | `1.829` (`40.43`) | **−44.3% / −57.6%** |
| `tld_buildings.gd` (×4) | `2.445` (`25.61`) | `1.170` (`9.64`) | **−52.1% / −62.4%** |
| `tld_billboards.gd` | `0.357` (`39.09`) | `0.004` (`0.06`) | **−98.9% / −99.8%** |
| `tld_mountains.gd` (×2) | `0.755` (`33.95`) | `0.005` (`0.02`) | **−99.3% / −99.9%** |
| **ИТОГО `_process`** | **`20.94 ms/f`** | **`10.32 ms/f`** | **−50.7%** |

* `A–B–B–A` (Фаза 2B, Phase S, 100% `mp=8`, без `Meter`): **`10.20 → 23.11 FPS (+126.6%)`**, med `88.01 → 36.18 ms`, P95 `158.69 → 94.42 ms`, `>100 ms`: `39.4% → 4.1%`.
* Combo (`DeepOpt` + FrameTime 2.1, Фаза 2B): **`27.59 FPS`**, med `33.25 ms`, P95 `61.87 ms`, max `88.61 ms`, **`>100 ms`: `0.0%`**.
* Контрольный прогон Фазы 2C (`sp_p2c_meters`, с `Meter` и `tyre_marks=true`): **`27.77 FPS`**, med `32.85 ms`, P95 `62.08 ms`, max `92.44 ms`, **`>100 ms`: `0.0%`**, `cacti=240/240`.
* Контрольный `sp_p2c_combo`: `19.29 FPS`, med `48.04 ms`, P95 `86.14 ms`, `>100 ms`: `2.6%`, `cacti=250/250` (разброс объясняется динамической физикой Jolt в `mp=8`).

## Реальный 2-peer LAN мультиплеер (парные прогоны, Фаза 2C)

**MP Client (`p2c_client_stock` → `p2c_client_deepopt`, `_process`):**
* `tld_villages.gd`: `9.540 (max 388.22) → 1.676 ms/f (max 35.65)` (**−82.4% / −90.8%**)
* `tld_cacti.gd`: `8.420 (max 17.27) → 4.011 ms/f (max 11.90)` (**−52.4% / −31.1%**)
* `tld_billboards.gd`: `2.233 (max 59.38) → 0.026 ms/f (max 1.45)` (**−98.8%**)
* `tld_mountains.gd`: `1.417 (max 93.00) → 0.005 ms/f (max 0.01)` (**−99.6%**)
* **ИТОГО `_process`: `32.60 → 15.56 ms/f` (−52.3%)**.

**MP Host (`p2c_host_stock` → `p2c_host_deepopt`, `_process`):**
* `tld_villages.gd`: `8.323 (max 492.22) → 2.905 ms/f (max 57.19)` (**−65.1% / −88.4%**)
* `tld_billboards.gd`: `1.710 (max 43.57) → 0.020 ms/f (max 0.91)` (**−98.8%**)
* `tld_mountains.gd`: `0.899 (max 40.14) → 0.006 ms/f (max 0.01)` (**−99.3%**)

**FPS и инварианты:**
* `p2c_host_combo` (`mp=8`, `n=261`): **`21.73 FPS`**, med `43.65 ms`, P95 `79.75 ms`, `>100 ms`: `0.4%`, `cacti=506/506`, `N923` diff **`0.16 m`**.
* `p2c_client_deepopt` (`+Meter`): **`15.16 FPS`**, med `61.88 ms`, P95 `104.91 ms`, max `205.58` (vs stock `472.92`), `cacti=515/518`, `N923` diff **`0.10 m`**.
* Коллизии кактусов во всех прогонах: `99.4–100%` (`240/240`, `250/250`, `506/506`, `515/518`).
* Примечание: в парных прогонах обе стоковые сессии (`p2c_host_stock`, `p2c_client_stock`) оставались в фазе `BG.covered == true` (`mp=2`), тогда как `deepopt` перешёл в `mp=8`, поэтому честное сравнение потоков идёт по таблицам `_process` и по срезу `mp=8` (`p2c_host_combo`: `21.73 FPS`).
