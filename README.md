# DarkMatter — local AI agent for Mac

**DarkMatter is a free, open-source AI coding agent and workspace for Apple Silicon Macs.** It runs local LLMs such as Qwen4 on your own Mac, reads and edits your project files, runs commands, searches the web, creates PDFs and connects to external tools through MCP. Native SwiftUI, no Electron.

[Download the latest version](https://github.com/ricaan/DarkMatter/releases/latest) · [Website](https://andersslabs.com/apps/darkmatter/) · [Changelog](CHANGELOG.md) · [Español](#español)

## Features

- **Local AI models:** Qwen4 35B, Inkling and other models in the Splash catalog, with the engine included in the app.
- **Chat or Work:** ask quick questions in Chat, or give the agent a task in Work, where each task gets its own project. Unfinished projects wait for you in every new chat. Remove a project from the sidebar with a secondary click; its folder stays on your Mac.
- **Coding agent:** reads, writes and edits files, runs commands with your permission and follows your project's `AGENTS.md` and `CLAUDE.md`.
- **Pause, continue and undo:** pause a task and pick it up later, even after closing the app, or undo the files the agent changed.
- **Checks its own work:** choose commands per project, such as your tests. They run when the agent says it is done, and it fixes what fails, up to 3 rounds.
- **Agent Skills:** works with the open `SKILL.md` format, including the skills you already have for Claude Code. The agent can propose new ones and you decide.
- **Memory and scheduled tasks:** short facts kept on your Mac that you can edit, and tasks that run daily or weekly while the app is open.
- **MCP connections:** GitHub, web services and local programs as tools. Changes ask for your approval.
- **Made for 16 GB Macs:** "Save memory" limits how much of Qwen4 stays in RAM. On an M4 with 16 GB the engine went from 10.1 GB to 7.6 GB, and from 22–37 to 18–23 tokens per second.
- **Uses the memory of larger Macs:** from 32 GB, it asks for up to 256K tokens of context when the model leaves room.
- **Hybrid mode (optional):** Claude or Gemini plans with your own API key and your Mac does the work.
- **Vision, web search, image generation (beta) and PDF creation.**
- **Study tools:** ask about your PDFs, slides and Word documents, and make flashcards with spaced repetition, practice exams, a study plan and essay feedback. Each card keeps the sentence and page it comes from.
- English and Spanish, light and dark mode.

## Requirements

- A Mac with Apple Silicon (M1 or later)
- macOS 15 or later
- 16 GB of memory recommended for Qwen4
- Models are downloaded from inside the app

## Install

1. Download the ZIP from [Releases](https://github.com/ricaan/DarkMatter/releases/latest), unzip it and move `DarkMatter.app` to Applications.
2. Open it. The app is not notarized by Apple, so macOS blocks it the first time.
3. Go to **System Settings → Privacy & Security** and click **Open Anyway** next to DarkMatter.

To check the download, put the `.sha256` file in the same folder and run `shasum -a 256 -c DarkMatter-*-arm64.zip.sha256`.

## Privacy

In local mode your chats and files stay on your Mac. Web search, connections, downloads and the cloud modes use the internet. In hybrid mode, Claude or Gemini receives your message and earlier messages in the chat. The Claude key and connection keys are stored in the macOS Keychain; the Gemini key is stored in the app's preferences.

## Build from source

```bash
cd DarkMatterApp && swift build && swift test
```

`./package-app.sh` packages the app with the Splash engine from your installed `Splash.app`.

## License

Apache License 2.0. DarkMatter uses [Splash](https://github.com/incoai/splash) by Inco AI as its engine. See [CREDITS.md](CREDITS.md) and [NOTICE](NOTICE).

---

## Español

**DarkMatter es un agente de IA local, gratuito y de código abierto para Mac con Apple Silicon.** Usa modelos como Qwen4 en tu propia Mac, trabaja con los archivos de tu proyecto, ejecuta comandos con tu permiso, busca en la web, crea PDF y se conecta a otras herramientas con MCP.

- **Para estudiar:** tarjetas con repaso espaciado, exámenes de práctica, tutor, plan de estudio y revisión de ensayos a partir de tus PDF, diapositivas y documentos de Word.
- **Para empezar:** elige Chat para preguntas o Trabajo para tareas con su propio proyecto, y sigue con un clic los proyectos sin terminar.
- **Para programar:** comprueba su trabajo con tus comandos, usa skills, recuerda datos entre chats y ejecuta tareas programadas.

- **Requisitos:** Mac con Apple Silicon, macOS 15 o posterior y 16 GB de memoria recomendados para Qwen4.
- **Instalar:** descarga el ZIP de [Releases](https://github.com/ricaan/DarkMatter/releases/latest), descomprímelo y mueve `DarkMatter.app` a Aplicaciones. La primera vez, macOS la bloquea porque no está notarizada: ve a **Ajustes del Sistema → Privacidad y seguridad** y haz clic en **Abrir de todos modos**.
- **Privacidad:** en modo local, tus chats y archivos se quedan en tu Mac. La búsqueda web, las conexiones, las descargas y los modos en la nube usan internet.

Más información en [andersslabs.com](https://andersslabs.com/es/apps/darkmatter/).
