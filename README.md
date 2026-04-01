<div align="center">

# Nim Playground

![Demo](demo.gif)


LazyVim Trainer v2 — adaptive Vim shortcut training game. Nim + naylib → WebAssembly.

![JavaScript](https://img.shields.io/badge/JavaScript-F7DF1E?style=flat-square&logo=javascript&logoColor=white)
![Status](https://img.shields.io/badge/Status-Active-green?style=flat-square)

</div>

---

## Quick Start

```bash
git clone https://github.com/stussysenik/nim-playground.git
cd nim-playground
```

### Prerequisites

- [Nim](https://nim-lang.org/) compiler
- [naylib](https://github.com/planetis-m/naylib) (Nim raylib bindings)
- [Emscripten](https://emscripten.org/) (for the web build)

### Build

**Native (desktop):**
```bash
nim c -d:release lazyvim_trainer.nim
```

**Web (WebAssembly):**
```bash
nim c -d:release -d:emscripten lazyvim_trainer.nim
```

### Run

**Native:**
```bash
./lazyvim_trainer
```

**Web:** The WASM build requires special HTTP headers (COOP/COEP) for SharedArrayBuffer support. Use the included server:
```bash
python3 build/serve.py
```
Then open http://localhost:8080 in your browser.

## Screenshots

### Main Menu
![Main Menu](docs/assets/screenshots/01-main-menu.png)

### Skill Drill
Practice individual shortcuts with spaced repetition. A code grid shows context while you type the correct Vim command.

![Skill Drill](docs/assets/screenshots/02-drill-playing.png)

### Workflow Simulator
Multi-step real SWE scenarios (2-5 steps each). Complete each step in order to practice real editing workflows.

![Workflow Simulator](docs/assets/screenshots/03-workflow-playing.png)

### Pair Showdown
Forced binary choice for commonly confused shortcut pairs. Read the scenario, then press A or B to choose.

![Pair Showdown](docs/assets/screenshots/04-pair-playing.png)

### Skill Tree
Visual progression view with tier unlocks. Track mastery across Fundamentals, Power User, LazyVim, and Workflow Master tiers.

![Skill Tree](docs/assets/screenshots/05-skill-tree.png)

### Help
![Help](docs/assets/screenshots/06-help.png)
