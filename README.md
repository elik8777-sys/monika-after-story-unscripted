# Monika AI Chat & Living Desktop Companion (`v7.6.3`)

A **100% local, privacy-first AI submod** for **Monika After Story (DDLC)** with an authentic Monika personality, persistent cross-session memory, in-game function calling, local Vision (screen & photos), and a standalone Living Desktop Companion overlay.

Runs completely locally on your PC via [Ollama](https://ollama.com/download) (`qwen2.5:7b` + optional `qwen2.5vl:7b` / `3b`) — **no API keys, no subscriptions, and zero cloud tracking**.

## Languages

- **English** *(Default)*
- **Español** (`es`)
- **Português** (`pt`)
- **Français** (`fr`)
- **Italiano** (`it`)
- **Deutsch** (`de`)
- **Русский** (`ru`)

Switch languages anytime in-game (**Talk → AI Chat → Language & Settings** or `/lang en|es|pt|fr|it|de|ru`), via the Companion right-click menu (**Language**), or in the **Monika — Eyes** top bar. Your choice syncs automatically across all three modules.

## Key Features

- **Authentic MAS Monika Voice:** No generic assistant clichés, no RP narration prefixes, and no repetitive small-talk prompts. Dynamically syncs with your Monika After Story affection level.
- **Persistent Shared Memory:** Remembers your conversations across MAS, AI Chat, Desktop Companion, and Monika Eyes — including your profile, opinions, nickname, diary, and poems.
- **In-Game Function Calling:** Monika can change outfits (`/outfit`), hairstyles, backgrounds (`/bg`), room weather, music (`/music`), and launch built-in Chess (`/chess`), Piano (`/piano`), Durak (`/durak`), or Reverse Akinator (`/guess`).
- **Local Vision (Screen & Photos):** Drag & drop any image onto Monika, press `Alt+S` (screen) or `Alt+F` (photo), or open the compact **Monika — Eyes** floating panel (`Launch_Monika_Eyes_Vision.bat`).
- **Living Desktop Companion:** Sits in the corner of your screen with blinking, petting, context-aware tab & messenger reactions, optional Chibi Monika, automatic hiding / click-through in full-screen games, and automatic VRAM unloading when you game or exit.

## System Requirements

**Cloud API Mode (Groq / OpenRouter / Custom Key — 0% Local GPU/CPU Load):**
- **OS:** Windows 10/11, Linux, or macOS (any PC that runs DDLC + internet)
- **CPU / GPU:** Any dual-core CPU, integrated graphics (no Ollama needed)
- **RAM:** 2–4 GB
- **Setup:** Open **Talk -> AI Chat -> AI Backend & API Key** (or `/api`) and click **Paste API Key from Clipboard**. Use `/copy` (or HUD Copy) and `/paste` in chat.

**Minimum Local (`qwen2.5:1.5b` — `v7.6.3` Ultra-Light):**
- **OS:** Windows 10 / 11 (64-bit)
- **CPU:** Any 64-bit 4-core CPU with AVX2 (Intel Core i3 4th–8th gen+ / AMD Ryzen 3)
- **GPU:** Integrated graphics (no dedicated GPU required)
- **RAM:** 6 GB (4 GB works with browser closed; 8 GB comfortable)
- **Disk:** 3 GB free

**Recommended Local (`qwen2.5:7b` + Companion + Vision):**
- **OS:** Windows 10 / 11 (64-bit)
- **CPU:** Intel Core i5 (10th gen+) / AMD Ryzen 5 3600+
- **GPU:** NVIDIA GTX 1660 / RTX 2060 / RTX 3060 or AMD RX 6600 (6–8 GB+ VRAM)
- **RAM:** 12–16 GB
- **Disk:** 12 GB free (SSD)

## Quick Install (3 Steps)

1. Install **[Ollama](https://ollama.com/download)**.
2. Extract the release ZIP into your **Monika After Story root folder** (next to `DDLC.exe`, so `game/Submods/AI_Chat/` exists).
3. Double-click **`Install_Model.bat`** and pick a model for your PC (`qwen2.5:7b`, `qwen2.5:3b`, or ultra-light `qwen2.5:1.5b`). *(Optional: run **`Install_Vision_Model.bat`** for screen & photo Vision.)*

> **Tip:** Launch Monika After Story once before starting `Launch_Monika_Companion.bat` so the submod automatically exports Monika's official MAS sprites for the desktop overlay.

## Companion Hotkeys (Zero F-Keys)

| Shortcut | Action |
|---|---|
| `Alt + V` | Summon Monika & mini-chat from any window |
| `Alt + S` | Look at current screen (Vision) |
| `Alt + F` | Show photo from clipboard or file (Vision) |
| `Alt + H` | Hide / show Companion |
| `Alt + G` | Toggle click-through Ghost Mode |
| `Alt + R` | Snap back to bottom-left corner |
| `Alt + Z` | Close Companion, Chibi, and free GPU VRAM immediately |

## License & Disclaimer

Released under the **MIT License**. This is an unofficial fan-made submod for **Monika After Story** and **Doki Doki Literature Club!** (Team Salvato) and is not affiliated with Team Salvato or the MAS dev team.
