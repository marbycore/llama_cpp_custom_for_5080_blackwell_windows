# ⚡ Llama.cpp Blackwell RTX 5080 Custom Build (16 GB VRAM)

> **Run `Qwen4-35B-A3B` (`UD-IQ4_XS`, ~29.8 GB) at `128K`–`256K` context + optional `BF16` Vision (`mmproj`) inside just `16 GB VRAM` & `16 GB System RAM` on NVIDIA RTX 5080 (`sm_120a`) — up to `67.9 t/s` decode and `126.2 t/s` prompt prefill (even faster on 32–64 GB RAM!).**
> **Ejecutá `Qwen4-35B-A3B` (`UD-IQ4_XS`, ~29.8 GB) con contexto `128K`–`256K` + Visión `BF16` (`mmproj`) opcional en solo `16 GB de VRAM` y `16 GB de RAM` en NVIDIA RTX 5080 (`sm_120a`) — hasta `67.9 t/s` en generación y `126.2 t/s` en prefill (aún más rápido con 32–64 GB de RAM).**

[![Architecture: sm_120a](https://img.shields.io/badge/Architecture-NVIDIA%20Blackwell%20sm__120a-76B900?style=for-the-badge&logo=nvidia)](https://developer.nvidia.com)
[![Model: Qwen4-35B-A3B](https://img.shields.io/badge/Model-Qwen4--35B--A3B%20IQ4__XS-00B0FF?style=for-the-badge)](https://huggingface.co)
[![VRAM: 16 GB @ 256K Ctx](https://img.shields.io/badge/16GB%20VRAM-128K--256K%20Context-FF6F00?style=for-the-badge)](#measured-benchmarks--qwen4-35b-a3b-on-rtx-5080-16-gb-vram)
[![CUDA: 13.1 Native](https://img.shields.io/badge/CUDA-13.1%20Native-76B900?style=for-the-badge&logo=nvidia)](https://developer.nvidia.com/cuda-toolkit)
[![Release: v2.0.0 Portable](https://img.shields.io/badge/Release-v2.0.0%20Portable-00E676?style=for-the-badge)](https://github.com/marbycore/llama_cpp_custom_for_5080_blackwell_windows/releases)

---

# 🇺🇸 ENGLISH VERSION

## 🎯 What Makes This Repository Special?

Most `llama.cpp` forks and GUI wrappers either bundle heavy generic binaries, mix custom hacks into upstream C++ files, or leave you guessing which flags actually fit a **35B MoE model + 256K context into 16 GB of VRAM**.

This project solves all of that with a **100% portable, modular `custom_ui/` architecture** sitting cleanly on top of upstream `ggml-org/llama.cpp`:

1. **Drop-In Portable `custom_ui/` Folder:** Every custom script, dashboard, benchmark suite, Ollama shim, Tavily MCP setup, and updater lives inside `custom_ui/`. You can copy `custom_ui/` into *any* `llama.cpp` folder (official prebuilt or custom) and it works immediately — **zero hardcoded paths, zero PII, zero upstream source contamination**.
2. **Engineered for `Qwen4-35B-A3B` on 16 GB VRAM (RTX 5080 `sm_120a`):**
   - Fits the 2-shard **`UD-IQ4_XS` (~29.8 GB)** model with **128K (`131072`) or 256K (`262144`) context** and optional **`mmproj-BF16` Vision** inside **16 GB VRAM** using Engram CPU token-embedding offload (`--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-mib 0`), selective `--n-cpu-moe` (`14` for 128K, `18` for 256K), quantized KV cache (`-ctk q4_0 -ctv q4_0`), and Universal FlashAttention (`--flash-attn on`).
   - Auto-applies tuned presets for both **`Qwen4-35B-A3B (UD-IQ4_XS)`** and **`Qwen4-35B-A3B (UD-IQ3_XXS)`** the moment you pick the `.gguf` file.
3. **Full-Screen Benchmark Suite + Auto-Tuned `SET` + `.BAT` Exporter:**
   - Tests real-world inference using a complex single-shot WebGL/Three.js generation prompt, verifies 3D/JS validity, captures hardware telemetry, and ranks configs by context + speed.
   - Structured per-model/per-config pipeline (`custom_ui/benchmarks/runs/<model>/<config>_<id>/{html,logs,reports,meta.json}`), automatic config deduplication, and a single **`★ ACTIVO`** marker synced with the main dashboard's **Saved Configs** dropdown.
   - One-click **`Export .BAT`** generates a standalone portable launcher script with descriptive filename and `%USERPROFILE%` paths.
4. **Full Flag Transparency (`No flag` vs Explicit):** Every dropdown shows the exact underlying binary value when no flag is passed (e.g. `No flag (binary=512)`) vs explicit CLI flags.
5. **Dual-Mode Update Center:**
   - **Option 1 (Source + Native `sm_120a` Build):** Fetches `upstream/master`, shows commit/date & changelog, preserves `custom_ui/`, compiles natively with VS2022 MSBuild + CUDA 13.1, cleans intermediate files, and restarts.
   - **Option 2 (Official Prebuilt Release):** Downloads the latest official Windows CUDA release + `cudart` (~1 min, no compiling), cleans the old `build` folder, preserves `custom_ui/`, and restarts.
6. **Bilingual Live UI (`🇺🇸 English` / `🇪🇸 Español`)** + **Ollama Shim (`11434`)** + **Tavily Web Search MCP** (reads `$env:TAVILY_API_KEY` at runtime — never stored in repo files).

---

## 🖼️ Visual Tour — Built for Speed, Clarity & Zero Guesswork

### 1. Main Blackwell Dashboard — Total Flag Control & Auto-Presets
![Main Blackwell Dashboard](custom_ui/UI_dashboard.jpg)
*Stop fighting 20-flag `.bat` files or opaque wrappers. Pick your `.gguf` model, see live **Best Prefill / Best Decode** records right next to each model, switch **🇺🇸 English / 🇪🇸 Español** on the fly, load tested configs from **Saved Configs** (`★ ACTIVO`), and know at a glance what uses a binary default (`No flag`) vs an explicit CLI flag.*

### 2. Full-Screen Benchmark Suite — Measure Real Output, Pick the Winner & Export `.BAT`
![Full-Screen Benchmark Suite](custom_ui/UI_benchmark.jpg)
*Don't trust synthetic numbers alone: run a real single-shot WebGL/Three.js generation test, verify 3D/JS rendering, inspect color-coded quality & hardware telemetry, and rank configs by context + speed. Found your sweet spot? Click **`SET`** to mark it **`★ ACTIVO`** and apply it immediately — or click **`Export .BAT`** to generate a standalone portable launcher script.*

### 3. Dual-Mode Update Center — Compile Native `sm_120a` or Grab Prebuilt in 1 Minute
![Dual-Mode Update Center](custom_ui/UI_update.jpg)
*Stay up to date with `ggml-org/llama.cpp` without ever losing your setup. Compare your local build vs the latest **Source (`upstream/master`)** and **Official Prebuilt CUDA Release** side-by-side (dates, commit counts, changelog), and update in one click — `custom_ui/` is preserved automatically and old build artifacts are cleaned to save disk space.*

---

## 📊 Measured Benchmarks — `Qwen4-35B-A3B` on RTX 5080 (16 GB VRAM + 16 GB System RAM)

All measurements were recorded on a constrained **16 GB System RAM + 16 GB VRAM (NVIDIA RTX 5080)** laptop/PC with **`Qwen4-35B-A3B-UD-IQ4_XS`** (2 shards, ~29.8 GB total), `-ngl 99`, `-ub 1024`, `-ctk q4_0 -ctv q4_0`, `--flash-attn on`, `MTP=OFF`, `temp 0.7`, `--reasoning-budget 2048`, and Engram CPU offload (`--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-mib 0`). **On machines with 32–64 GB of System RAM, Engram mmap page-caching fits completely in RAM and achieves even higher throughput.**

| Context | Quantization | `--n-cpu-moe` | MMProj (Vision) | Prompt Prefill (Mean) | Generation / Decode (Mean) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **128K (`131072`)** | `UD-IQ4_XS` | `14` | OFF | **126.2 t/s** | **67.9 t/s** |
| **128K (`131072`)** | `UD-IQ4_XS` | `14` | ON (`mmproj-BF16`) | **116.0 t/s** | **67.6 t/s** |
| **256K (`262144`)** | `UD-IQ4_XS` | `18` | OFF | **96.2 t/s** | **56.1 t/s** |
| **256K (`262144`)** | `UD-IQ4_XS` | `18` | ON (`mmproj-BF16`) | **92.1 t/s** | **58.4 t/s** |

> [!TIP]
> **Why `MTP=OFF` on `UD-IQ4_XS`?** At 128K–256K context inside 16 GB VRAM, keeping MTP draft disabled frees ~415 MiB of critical VRAM headroom and delivers higher sustained decode throughput (`67.9 t/s` at 128K, `56.1 t/s` at 256K) with zero OOM risk. For smaller quants like **`UD-IQ3_XXS`**, the launcher automatically enables `MTP=ON (n=3)` with `--n-cpu-moe 10` and `--moe-cache-mib auto`.

---

## 📦 Quick Start (Zero-Install Portable)

1. **Download & Extract** the portable release ZIP anywhere (e.g., `C:\llama-cpp-blackwell`). All CUDA 13.1 runtime DLLs (`cublas64_13.dll`, `cublasLt64_13.dll`) and VC++ runtimes are bundled.
2. **Launch:** Double-click `custom_ui\Llama-Server_RTX5080.bat` (or run `custom_ui\make_lnk.vbs` once to create a Desktop shortcut).
3. **Pick Model & Language:** Select `🇺🇸 English` or `🇪🇸 Español` in the top-right dropdown, choose your `.gguf` model (`Qwen4-35B-A3B` presets load automatically), or select a tested config from **Saved Configs**.
4. **Start Server:** Click **LAUNCH BLACKWELL LAB**. The console displays the exact flag banner and opens `http://127.0.0.1:5050/#/`.
5. **Benchmark & Export `.BAT`:** Click **BENCHMARKING** to run benchmarks, compare configs, apply (`SET`), or export a standalone `.bat` (`Export .BAT`).
6. **Optional Integrations:**
   - **Ollama Clients:** Connect Open WebUI / Continue / etc. to `http://127.0.0.1:11434` via `ollama_shim.js`.
   - **Tavily Web Search:** Set `TAVILY_API_KEY` in your Windows environment variables before launching to enable live web search in the `llama-server` Web UI.

---

## 🧩 Repository & Portable Structure

```text
├── build/bin/Release/
│   ├── llama-server.exe               # Native Blackwell sm_120a binary (CUDA 13.1 + BoringSSL)
│   └── *.dll                          # Bundled CUDA 13.1 & MSVC runtime DLLs
└── custom_ui/                         # 100% portable — drop into any llama.cpp folder
    ├── Llama-Server_RTX5080.bat       # Main launcher entry point
    ├── launcher_gui.ps1               # Bilingual dashboard, model presets & config sync
    ├── benchmark_dashboard.ps1        # Full-screen benchmark suite, Auto Report & .BAT exporter
    ├── verify_html_headless.js        # Headless WebGL/3D output verifier
    ├── ollama_shim.js                 # Ollama-compatible API proxy (port 11434)
    ├── setup_tavily_mcp.ps1           # Runtime Tavily MCP builder (reads $env:TAVILY_API_KEY)
    ├── compilar_para_5080.ps1/.bat    # Native sm_120a VS2022 + CUDA 13.1 build script
    ├── update_llamacpp_worker.ps1     # Dual-mode updater (Source build or Prebuilt ZIP)
    ├── make_lnk.vbs                   # Portable Desktop shortcut creator
    └── release_notes_v200.md          # Bilingual v2.0.0 release notes
```

---
---

# 🇪🇸 VERSIÓN EN ESPAÑOL

## 🎯 ¿Qué hace especial a este repositorio?

La mayoría de los forks y wrappers de `llama.cpp` usan binarios genéricos pesados, mezclan parches propios dentro del código C++ de upstream o te dejan adivinando qué combinación de flags entra realmente para correr un **modelo MoE de 35B + contexto de 256K en solo 16 GB de VRAM**.

Este proyecto resuelve todo eso con una **arquitectura 100% portable y modular dentro de `custom_ui/`**, apoyada limpiamente sobre `ggml-org/llama.cpp`:

1. **Carpeta `custom_ui/` 100% Portable (Drop-In):** Todos los scripts propios, dashboards, suite de benchmarking, shim de Ollama, MCP de Tavily y actualizadores viven dentro de `custom_ui/`. Podés copiar `custom_ui/` en *cualquier* carpeta de `llama.cpp` (oficial o custom) y funciona al instante — **sin rutas hardcodeadas, sin datos personales y sin ensuciar el código upstream**.
2. **Optimizado para `Qwen4-35B-A3B` en 16 GB de VRAM (RTX 5080 `sm_120a`):**
   - Permite correr el modelo **`UD-IQ4_XS` (2 shards, ~29.8 GB)** con **128K (`131072`) o 256K (`262144`) de contexto** y **Visión `mmproj-BF16`** opcional dentro de **16 GB de VRAM** gracias al offload selectivo de Engram a CPU (`--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-mib 0`), `--n-cpu-moe` (`14` en 128K, `18` en 256K), KV cache cuantizado (`-ctk q4_0 -ctv q4_0`) y FlashAttention universal (`--flash-attn on`).
   - Aplica automáticamente presets afinados tanto para **`Qwen4-35B-A3B (UD-IQ4_XS)`** como para **`Qwen4-35B-A3B (UD-IQ3_XXS)`** al seleccionar el `.gguf`.
3. **Suite de Benchmarking en Pantalla Completa + `SET` + Exportador `.BAT`:**
   - Evalúa velocidad real de prefill/decode con un prompt complejo WebGL/Three.js en one-shot, verifica si el 3D/JS funciona, captura telemetría del hardware y ordena por contexto + velocidad.
   - Pipeline organizado por modelo y configuración (`custom_ui/benchmarks/runs/<modelo>/<config>_<id>/{html,logs,reports,meta.json}`), deduplicación automática de configuraciones e indicador único **`★ ACTIVO`** sincronizado con **Configs Guardadas** del dashboard principal.
   - Botón **`Exportar .BAT`** que genera un lanzador `.bat` independiente con nombre descriptivo y rutas `%USERPROFILE%`.
4. **Transparencia Total de Flags (`Sin flag` vs Explícito):** Cada selector muestra el valor real que usa el binario cuando no se pasa flag (ej. `Sin flag (binario=512)`) frente a los flags explícitos.
5. **Centro de Actualización Dual:**
   - **Opción 1 (Código Fuente + Compilación Nativa `sm_120a`):** Trae `upstream/master`, muestra fecha/commits/mejoras, preserva `custom_ui/`, compila con VS2022 MSBuild + CUDA 13.1, limpia archivos intermedios y reinicia.
   - **Opción 2 (Build Precompilado Oficial):** Descarga el último ZIP oficial CUDA + `cudart` (~1 min, sin compilar), borra la carpeta `build` vieja, preserva `custom_ui/` y reinicia.
6. **UI Bilingüe en Vivo (`🇪🇸 Español` / `🇺🇸 English`)** + **Shim de Ollama (`11434`)** + **Búsqueda Web Tavily MCP** (lee `$env:TAVILY_API_KEY` en ejecución — nunca se guarda en archivos del repo).

---

## 🖼️ Tour Visual — Diseñado para Velocidad, Claridad y Cero Prueba y Error

### 1. Dashboard Principal Blackwell — Control Total de Flags y Presets Automáticos
![Dashboard Principal Blackwell](custom_ui/UI_dashboard.jpg)
*Dejá de pelearte con archivos `.bat` interminables o interfaces cerradas. Elegí tu `.gguf`, mirá tus récords reales de **Mejor Prefill / Mejor Decode** junto a cada modelo, cambiá entre **🇪🇸 Español / 🇺🇸 English** en vivo, cargá configuraciones probadas desde **Configs Guardadas** (`★ ACTIVO`) y diferenciá al instante qué usa el valor por defecto del binario (`Sin flag`) frente a cada flag explícito.*

### 2. Suite de Benchmarking en Pantalla Completa — Medí Resultados Reales y Exportá tu `.BAT`
![Suite de Benchmarking en Pantalla Completa](custom_ui/UI_benchmark.jpg)
*No te fíes solo de números sintéticos: ejecutá una prueba real de generación WebGL/Three.js en one-shot, verificá si el 3D/JS funciona, revisá la calidad por colores y telemetría de hardware, y ordená por contexto + velocidad. ¿Encontraste tu configuración ideal? Pulsá **`SET`** para marcarla **`★ ACTIVO`** y aplicarla al instante, o **`Exportar .BAT`** para generar un script portable listo para usar.*

### 3. Centro de Actualización Dual — Compilación Nativa `sm_120a` o Precompilado en 1 Minuto
![Centro de Actualización Dual](custom_ui/UI_update.jpg)
*Mantenete al día con `ggml-org/llama.cpp` sin perder nada de tu entorno. Compará cara a cara tu compilación actual frente al último **Código Fuente (`upstream/master`)** y el **Release Precompilado Oficial** (fechas, commits y mejoras), y actualizá en un clic — `custom_ui/` se preserva intacto y los archivos viejos se limpian para ahorrar disco.*

---

## 📊 Benchmarks Medidos — `Qwen4-35B-A3B` en RTX 5080 (16 GB VRAM + 16 GB RAM)

Mediciones reales realizadas en un equipo con **solo 16 GB de RAM del sistema y 16 GB de VRAM (NVIDIA RTX 5080)** usando **`Qwen4-35B-A3B-UD-IQ4_XS`** (2 shards, ~29.8 GB totales), `-ngl 99`, `-ub 1024`, `-ctk q4_0 -ctv q4_0`, `--flash-attn on`, `MTP=OFF`, `temp 0.7`, `--reasoning-budget 2048` y Engram en CPU (`--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-mib 0`). **En PCs con 32–64 GB de RAM, la caché mmap de Engram entra completa en memoria y las velocidades son aún mayores.**

| Contexto | Cuantización | `--n-cpu-moe` | MMProj (Visión) | Prompt Prefill (Media) | Generación / Decode (Media) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **128K (`131072`)** | `UD-IQ4_XS` | `14` | OFF | **126.2 t/s** | **67.9 t/s** |
| **128K (`131072`)** | `UD-IQ4_XS` | `14` | ON (`mmproj-BF16`) | **116.0 t/s** | **67.6 t/s** |
| **256K (`262144`)** | `UD-IQ4_XS` | `18` | OFF | **96.2 t/s** | **56.1 t/s** |
| **256K (`262144`)** | `UD-IQ4_XS` | `18` | ON (`mmproj-BF16`) | **92.1 t/s** | **58.4 t/s** |

> [!TIP]
> **¿Por qué `MTP=OFF` en `UD-IQ4_XS`?** En contextos de 128K–256K dentro de 16 GB de VRAM, desactivar el draft MTP libera ~415 MiB de VRAM crítica y logra mayor velocidad sostenida de decode (`67.9 t/s` en 128K, `56.1 t/s` en 256K) sin riesgo de OOM. En cuantizaciones más livianas como **`UD-IQ3_XXS`**, el lanzador activa automáticamente `MTP=ON (n=3)` con `--n-cpu-moe 10` y `--moe-cache-mib auto`.

---

## 📦 Inicio Rápido (Portable Sin Instalación)

1. **Descargá y descomprimí** el ZIP portable en cualquier carpeta (ej. `C:\llama-cpp-blackwell`). Todas las DLLs de CUDA 13.1 (`cublas64_13.dll`, `cublasLt64_13.dll`) y VC++ ya vienen incluidas.
2. **Ejecutá:** Doble clic en `custom_ui\Llama-Server_RTX5080.bat` (o ejecutá `custom_ui\make_lnk.vbs` una vez para crear el acceso directo en el Escritorio).
3. **Elegí Modelo e Idioma:** Seleccioná `🇪🇸 Español` o `🇺🇸 English` arriba a la derecha, elegí tu `.gguf` (los presets de `Qwen4-35B-A3B` se cargan solos) o seleccioná una configuración desde **Configs Guardadas**.
4. **Iniciar Servidor:** Presioná **LANZAR LABORATORIO BLACKWELL**. La consola mostrará el banner completo con los flags activos y abrirá `http://127.0.0.1:5050/#/`.
5. **Benchmark y Exportar `.BAT`:** Presioná **BENCHMARKING** para correr pruebas, comparar resultados, aplicar (`SET`) o exportar un `.bat` portable (`Exportar .BAT`).
6. **Integraciones Opcionales:**
   - **Clientes Ollama:** Conectá Open WebUI / Continue / etc. a `http://127.0.0.1:11434` mediante `ollama_shim.js`.
   - **Búsqueda Web Tavily:** Definí `TAVILY_API_KEY` en tus variables de entorno de Windows antes de iniciar para habilitar búsqueda web en la Web UI de `llama-server`.
