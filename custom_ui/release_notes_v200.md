# ⚡ Llama.cpp Blackwell RTX 5080 Custom Build v2.0.0 — Portable Edition

> **Run `Qwen4-35B-A3B` (`UD-IQ4_XS`, ~29.8 GB) at `128K`–`256K` context + optional `BF16` Vision (`mmproj`) on JUST `16 GB VRAM` & `16 GB System RAM` — up to `67.9 t/s` decode & `126.2 t/s` prompt prefill!** *(Even faster on 32–64 GB RAM.)*
> **Ejecutá `Qwen4-35B-A3B` (`UD-IQ4_XS`, ~29.8 GB) con `128K`–`256K` de contexto + Visión `BF16` (`mmproj`) opcional en SOLO `16 GB de VRAM` y `16 GB de RAM` — ¡hasta `67.9 t/s` en decode y `126.2 t/s` en prefill!** *(Aún más rápido con 32–64 GB de RAM.)*

---

## 🔥 Highlight: 35B MoE + 256K Context + Vision in 16 GB VRAM / 16 GB RAM

All numbers below were measured on an **NVIDIA RTX 5080 (`16 GB VRAM`)** with **only `16 GB System RAM`**, using `Qwen4-35B-A3B-UD-IQ4_XS` (2 shards, ~29.8 GB total), `-ngl 99`, `-ub 1024`, `-ctk q4_0 -ctv q4_0`, `--flash-attn on`, `MTP=OFF`, `temp 0.7`, `--reasoning-budget 2048`, and Engram CPU offload (`--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-mib 0`):

| Context / Contexto | Quant / Cuant | `--n-cpu-moe` | MMProj (Vision) | Prefill (Mean) | Decode (Mean) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **128K (`131072`)** | `UD-IQ4_XS` | `14` | OFF | **126.2 t/s** | **67.9 t/s** |
| **128K (`131072`)** | `UD-IQ4_XS` | `14` | ON (`mmproj-BF16`) | **116.0 t/s** | **67.6 t/s** |
| **256K (`262144`)** | `UD-IQ4_XS` | `18` | OFF | **96.2 t/s** | **56.1 t/s** |
| **256K (`262144`)** | `UD-IQ4_XS` | `18` | ON (`mmproj-BF16`) | **92.1 t/s** | **58.4 t/s** |

> 💡 **Why 64 GB RAM makes it even faster:** On 16 GB RAM, Engram mmap pages stream from NVMe under memory pressure. On **32–64 GB System RAM**, the entire Engram table stays resident in OS page cache — eliminating disk I/O stalls and boosting sustained throughput further.

---

## 🚀 What's New in v2.0.0 / Novedades de v2.0.0

### 🇺🇸 English
- **100% Portable Drop-In `custom_ui/` Architecture:** Every custom script, dashboard, benchmark suite, shim, MCP setup, and updater lives inside `custom_ui/`. Copy `custom_ui/` into *any* `llama.cpp` folder (official or custom) and it works out of the box — zero hardcoded paths, zero PII, zero upstream C++ contamination.
- **Tuned `Qwen4-35B-A3B` Auto-Presets:**
  - **`UD-IQ4_XS`:** Auto-sets `128K` ctx, `-ngl 99`, `--n-cpu-moe 14`, `-t 12`, `-ub 1024`, `q4_0` KV, `MTP=OFF`, Engram CPU offload (`--moe-cache-mib 0`), `temp 0.7`, `--reasoning-budget 2048`.
  - **`UD-IQ3_XXS`:** Auto-sets `128K` ctx, `-ngl 99`, `--n-cpu-moe 10`, `-t 12`, `-ub 1024`, `q4_0` KV, `MTP=ON (n=3)`, Engram (`--moe-cache-mib auto`), `temp 1.0`, `--reasoning-budget 512`.
- **Full-Screen Benchmark Suite + `.BAT` Exporter:**
  - Runs a real one-shot WebGL/Three.js generation prompt, verifies 3D/JS output, captures hardware snapshot, and ranks configs by context + speed.
  - Organized pipeline (`custom_ui/benchmarks/runs/<model>/<config>_<id>/{html,logs,reports,meta.json}`), zero duplicate configs, single **`★ ACTIVO`** marker synced with **Saved Configs** in the main dashboard.
  - **`Export .BAT`** creates a standalone portable `.bat` launcher with descriptive filename and `%USERPROFILE%` paths.
- **Dual-Mode Update Center:** Update via **Source + Native `sm_120a` Build** (VS2022 + CUDA 13.1, auto-cleans intermediates) OR **Official Prebuilt CUDA Release** (~1 min, no compiling, auto-cleans old `build/`).
- **Bilingual Live UI (`🇺🇸 English` / `🇪🇸 Español`)** + **Ollama Shim (`11434`)** + **Tavily Web Search MCP** (`$env:TAVILY_API_KEY`).

### 🇪🇸 Español
- **Arquitectura 100% Portable `custom_ui/` (Drop-In):** Todos los scripts, dashboards, suite de benchmarks, shim, MCP y actualizadores viven dentro de `custom_ui/`. Copiá `custom_ui/` a *cualquier* carpeta de `llama.cpp` y funciona al instante — cero rutas fijas, cero datos personales, cero parches en el código upstream.
- **Presets Automáticos para `Qwen4-35B-A3B`:**
  - **`UD-IQ4_XS`:** Configura `128K` ctx, `-ngl 99`, `--n-cpu-moe 14`, `-t 12`, `-ub 1024`, KV `q4_0`, `MTP=OFF`, offload Engram (`--moe-cache-mib 0`), `temp 0.7`, `--reasoning-budget 2048`.
  - **`UD-IQ3_XXS`:** Configura `128K` ctx, `-ngl 99`, `--n-cpu-moe 10`, `-t 12`, `-ub 1024`, KV `q4_0`, `MTP=ON (n=3)`, Engram (`--moe-cache-mib auto`), `temp 1.0`, `--reasoning-budget 512`.
- **Suite de Benchmarking en Pantalla Completa + Exportador `.BAT`:**
  - Evalúa generación real WebGL/Three.js one-shot, valida 3D/JS, registra hardware y ordena por contexto + velocidad.
  - Pipeline organizado (`custom_ui/benchmarks/runs/<modelo>/<config>_<id>/{html,logs,reports,meta.json}`), sin configuraciones duplicadas y con indicador único **`★ ACTIVO`** sincronizado con **Configs Guardadas** del dashboard principal.
  - **`Exportar .BAT`** genera un lanzador `.bat` independiente con nombre descriptivo y rutas `%USERPROFILE%`.
- **Centro de Actualización Dual:** Actualizá por **Código Fuente + Compilación Nativa `sm_120a`** (VS2022 + CUDA 13.1, limpia intermedios) O por **Release Precompilado Oficial** (~1 min, sin compilar, borra la carpeta `build/` vieja).
- **UI Bilingüe (`🇪🇸 Español` / `🇺🇸 English`)** + **Shim Ollama (`11434`)** + **Tavily Web Search MCP** (`$env:TAVILY_API_KEY`).

---

## 📦 Quick Start / Inicio Rápido (Portable ZIP)

1. **Download & Extract / Descargá y descomprimí** `Llama-cpp-Blackwell-RTX5080-v2.0.0-portable-win-cuda13.1-x64.zip` anywhere (all CUDA 13.1 & VC++ DLLs are bundled).
2. **Run / Ejecutá:** Double-click `custom_ui\Llama-Server_RTX5080.bat` (or `custom_ui\make_lnk.vbs` for a Desktop shortcut).
3. **Launch / Lanzá:** Pick your `.gguf` model (`Qwen4-35B-A3B` auto-tunes), click **LAUNCH BLACKWELL LAB**, and open `http://127.0.0.1:5050/#/` (or `http://127.0.0.1:11434` for Ollama clients).

## 🧩 Portable ZIP Structure / Estructura del ZIP Portable

```text
├── README.md
├── custom_ui/                         # Portable UI, presets, benchmark suite, shim & updater
│   ├── Llama-Server_RTX5080.bat
│   ├── launcher_gui.ps1
│   ├── benchmark_dashboard.ps1
│   ├── verify_html_headless.js
│   ├── ollama_shim.js
│   ├── setup_tavily_mcp.ps1
│   ├── update_llamacpp_worker.ps1
│   ├── compilar_para_5080.ps1 / .bat
│   ├── make_lnk.vbs
│   └── release_notes_v200.md
└── build/bin/Release/                 # Native Blackwell sm_120a binaries + CUDA 13.1 & VC++ DLLs
```

**Requirements / Requisitos:** NVIDIA RTX 5080 / 5090 (Blackwell `sm_120`), NVIDIA Driver 570+, Windows 10/11 x64.
