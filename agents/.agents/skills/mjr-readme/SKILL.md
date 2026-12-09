---
name: mjr-readme
description: MJR's README template, usable for anyone's project - emoji title, shields.io badges, features, tech stack, install, usage, project structure, contributing, license, and a Connect footer built from the author details the user gives. Use whenever the user asks to create, generate, improve, or fix a README, project docs, or a GitHub repo description, even if they don't say "template".
---

# mjr-readme

Generate README.md files in this template's style for any author. Nothing about the author is assumed or
hardcoded: name and links come from the user. Always inspect the actual repo first. Never write from assumptions.

## Before writing

1. Read `pyproject.toml` / `package.json` / `requirements.txt`, the folder tree, entry points, `Dockerfile`, `docker-compose.yml`, `.env.example`.
2. Take versions, commands, ports, and env vars from those files. Do not guess.
3. Find the real GitHub URL (`git remote get-url origin`). Never leave `yourusername` or similar placeholders.
4. Decide which optional sections apply (see table at the bottom). Delete sections that don't apply. Do not pad.
5. **Ask the user for the author details every time** before writing the footer, in one question:
   - the name to show ("Built with ❤️ by …");
   - which links to show, each with its URL: portfolio, LinkedIn, GitHub, YouTube, X, Fiverr, Upwork, other.
   Show only the links the user gives. Never fill one in from memory, the git config or an earlier project.
   If the user says no footer, leave section 17 out.

## Output structure (in this order)

### 0. Hugging Face frontmatter (only if the project deploys to HF Spaces)

```yaml
---
title: <Project Name>
emoji: <emoji>
colorFrom: red
colorTo: red
sdk: docker
app_port: 7860
pinned: false
license: mit
---
```

### 1. Title + badges

```markdown
# <emoji> <Project Name>

![Python](https://img.shields.io/badge/Python-3.13+-blue.svg?style=for-the-badge&logo=python&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.128+-009688.svg?style=for-the-badge&logo=fastapi&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green.svg?style=for-the-badge)
```

- One badge per main technology, plus License. Max 6.
- Versions must match the dependency files.
- Add a `Live` badge linking to the deployed URL if one exists.
- Centered `<div align="center">` wrapper is fine for ML/notebook projects.

### 2. One-paragraph pitch

2-3 sentences. What it does, for whom, key tech in **bold**. No filler words like "state-of-the-art", "revolutionary", "premium", "powerful".

### 3. Links row (if deployed)

```markdown
[**Live Demo**](URL) · [Report Bug](ISSUES_URL) · [Request Feature](ISSUES_URL)
```

### 4. Demo

```markdown
<p align="center">
  <img src="./assets/demo.gif" alt="<Project> Demo" width="720" />
</p>
```

Only include if `assets/demo.gif` or an image exists. Otherwise leave out the section. Never leave an HTML comment saying "replace this".

### 5. ✨ Features

4-8 bullets. Format: `- **Bold feature name**: one-line concrete description.` Describe what the user can do, with numbers where real (e.g. "sub-200ms round-trip"). No unverifiable claims.

### 6. 🛠️ Tech Stack

- Simple projects: bullet list with linked names and a short role each.
- Multi-layer projects: table with `Layer | Technologies` (Backend, Frontend, Infra).

### 7. 🏗️ Architecture (only for systems with a data flow: websockets, agents, pipelines)

ASCII diagram in a fenced code block. Show the actual flow of data between components.

### 8. 📦 Installation

- Prerequisites with versions.
- Numbered steps, each with a fenced `bash` block: clone, backend setup, frontend setup.
- Use the project's real package manager (`uv sync`, `npm install`, `pip install -e .`). Prefer `uv` for Python if `uv.lock` exists.
- Include `.env.example` copy step and the env vars with defaults if any.

### 9. 🎮 Usage

Numbered steps: how to run, what URL to open, what to click. Match the real UI labels.

### 10. 🔌 API Reference (only if the project exposes an API)

Table: `Method | Endpoint | Description`.

### 11. ⚙️ Configuration (only if there are runtime settings)

JSON example plus a table: `Parameter | Default | Description`.

### 12. 🐳 Docker (only if a Dockerfile / compose file exists)

```bash
docker compose up --build
```

Port table for each service.

### 13. 📂 Project Structure

Fenced code block (`text`) tree with a short `# comment` per important file/folder. Generate from the real tree. Skip `node_modules`, `.venv`, `__pycache__`, lockfiles noise.

### 14. 🌍 Deployment (only if deployed)

Platform + live URL. One or two lines.

### 15. 🤝 Contributing

Keep short: fork, branch, commit, push, PR. Same 5 numbered steps every time:

```markdown
1. Fork the repository.
2. Create your feature branch (`git checkout -b feature/AmazingFeature`).
3. Commit your changes (`git commit -m 'Add some AmazingFeature'`).
4. Push to the branch (`git push origin feature/AmazingFeature`).
5. Open a Pull Request.
```

### 16. 📜 License

```markdown
This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
```

Only claim MIT if a LICENSE file exists or the user confirms. If missing, tell the user to add one.

### 17. 🌐 Connect footer (last; built from the user's answers)

Same look every time: one shields.io badge per link, `for-the-badge` style, centered, then one line with the
name. Keep the badge for each link exactly as below; leave out any link the user did not give.

```markdown
---

## 🌐 Connect

<div align="center">

<a href="<PORTFOLIO_URL>"><img src="https://img.shields.io/badge/<NAME_URL_ENCODED>-Portfolio-39ff14?style=for-the-badge&logo=googlechrome&logoColor=white&labelColor=000000" alt="Portfolio" /></a>
<a href="<LINKEDIN_URL>"><img src="https://img.shields.io/badge/LinkedIn-0A66C2?style=for-the-badge&logo=linkedin&logoColor=white" alt="LinkedIn" /></a>
<a href="<GITHUB_URL>"><img src="https://img.shields.io/badge/GitHub-181717?style=for-the-badge&logo=github&logoColor=white" alt="GitHub" /></a>
<a href="<YOUTUBE_URL>"><img src="https://img.shields.io/badge/YouTube-FF0000?style=for-the-badge&logo=youtube&logoColor=white" alt="YouTube" /></a>
<a href="<X_URL>"><img src="https://img.shields.io/badge/X-000000?style=for-the-badge&logo=x&logoColor=white" alt="X" /></a>
<a href="<FIVERR_URL>"><img src="https://img.shields.io/badge/Fiverr-1DBF73?style=for-the-badge&logo=fiverr&logoColor=white" alt="Fiverr" /></a>
<a href="<UPWORK_URL>"><img src="https://img.shields.io/badge/Upwork-14A800?style=for-the-badge&logo=upwork&logoColor=white" alt="Upwork" /></a>

<sub>Built with ❤️ by <AUTHOR_NAME>.</sub>

</div>
```

- `<NAME_URL_ENCODED>`: the author's short name for the portfolio badge, spaces as `%20`, dashes as `--`.
- A link the user gives that has no badge above: the same `for-the-badge` style with the site's logo
  (simpleicons name) and brand colour.
- No placeholder may be left in the file. A link without a URL is removed, not left empty.

## Section applicability

| Project type | Include |
|---|---|
| Web app (FE + BE) | 1-6, 8-9, 13, 15-17; add 7, 10-12, 14 if they apply |
| ML / notebooks | 1-2, 4-6, 8-9 (chapter list), 13, 15-17 |
| CLI / library | 1-2, 5-6, 8-9, 10 (if API), 13, 15-17 |
| Client / private project | Ask the user before adding the Connect footer or Contributing |

## Style rules

- Section headings get one emoji each, as listed above.
- Every command must be copy-pasteable and verified against the repo.
- Every claim must exist in the code. No invented features.
- No meta sections (e.g. "LinkedIn Showcase Tips", "You are here!"). A README documents the project, not the author's promo plan.
- No leftover placeholders: `yourusername`, `TODO`, "replace with your demo".
- Keep model names, ports, and env var names identical across Installation, Usage, Docker, and Configuration.
- Tone: concrete and direct. Short sentences.

## After writing

List anything missing that blocks a complete README (no LICENSE file, no demo asset, no `.env.example`, unverified command) in 3 lines max.
