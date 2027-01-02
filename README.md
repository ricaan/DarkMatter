# DarkMatter — local AI agent for Mac

**DarkMatter is a free, open-source AI coding agent and workspace for Apple Silicon Macs.** It runs local LLMs such as Qwen4 on your own Mac, reads and edits your project files, runs commands, searches the web, creates PDFs and connects to external tools through MCP. Native SwiftUI, no Electron.

[Download the latest version](https://github.com/ricaan/DarkMatter/releases/latest) · [Website](https://andersslabs.com/apps/darkmatter/) · [Changelog](CHANGELOG.md) · [Español](#español)

## Features

- **Local AI models:** Qwen4 35B, Inkling and other models in the Splash catalog, with the engine included in the app.
- **Chat or Work:** ask quick questions in Chat, or give the agent a task in Work, where each task gets its own project. Unfinished projects wait for you in every new chat. Remove a project from the sidebar with a secondary click; its folder stays on your Mac.
- **Coding agent:** reads, writes and edits files, runs commands with your permission and follows your project's `AGENTS.md` and `CLAUDE.md`.
- **Pause, continue and undo:** pause a task and pick it up later, even after closing the app, or undo the files the agent changed.
- **Write while it works:** send another message during a task. The agent reads it before the next step and adds it to what it is doing.
- **Checks its own work:** choose commands per project, such as your tests. They run when the agent says it is done, and it fixes what fails, up to 3 rounds.
- **Agent Skills:** works with the open `SKILL.md` format, including the skills you already have for Claude Code. The agent can propose new ones and you decide.
- **Memory and scheduled tasks:** short facts kept on your Mac that you can edit, and tasks that run daily or weekly while the app is open.
- **MCP connections:** GitHub, web services and local programs as tools. Changes ask for your approval.
- **Made for 16 GB Macs:** "Save memory" limits how much of Qwen4 stays in RAM. On an M4 with 16 GB the engine went from 10.1 GB to 7.6 GB, and from 22–37 to 18–23 tokens per second.
- **Uses the memory of larger Macs:** from 32 GB, it asks for up to 256K tokens of context when the model leaves room.
- **Hybrid mode (optional):** Claude or Gemini plans with your own API key and your Mac does the work. DarkMatter says what is sent and asks before the first message.
- **Create and edit pictures on your Mac (beta):** describe a picture, or attach a photo and write what to change. Edits run locally with FLUX.2 klein and keep the original.
- **Vision, web search with sources and PDF creation.**
- **Study tools:** ask about your PDFs, slides and Word documents, and make flashcards with spaced repetition, practice exams, a study plan and essay feedback. Each card keeps the sentence and page it comes from.
- **Keeps working with the window closed (optional):** an icon in the menu bar shows the state of the task.
- English and Spanish, light and dark mode, and an optional design in relief.

### Coming soon: DarkMatter for iPhone

Follow and control the agent on your Mac from your iPhone: read and write in your chats, approve actions with Face ID, pause or stop a task and see the files that changed. The work stays on your Mac and the connection is end-to-end encrypted. It is in development and not available yet.

See every feature with screenshots in the [feature guide (PDF)](https://andersslabs.com/assets/docs/darkmatter-features-en.pdf).

## Requirements

- A Mac with Apple Silicon (M3 or later)
- macOS 26.4 or later
- 16 GB of memory recommended for Qwen4
- Models are downloaded from inside the app

## Install

1. Download the ZIP from [Releases](https://github.com/ricaan/DarkMatter/releases/latest), unzip it and move `DarkMatter.app` to Applications.
2. Open it. The app is not notarized by Apple, so macOS blocks it the first time.
3. Go to **System Settings → Privacy & Security** and click **Open Anyway** next to DarkMatter.

To check the download, put the `.sha256` file in the same folder and run `shasum -a 256 -c DarkMatter-*-arm64.zip.sha256`.

## Privacy

DarkMatter has no account, analytics, telemetry or ads. Read the [privacy audit (PDF)](https://andersslabs.com/assets/docs/darkmatter-privacy-audit-en.pdf).

In local mode your chats and files stay on your Mac. Web search, connections, downloads and the cloud modes use the internet. In hybrid mode, Claude or Gemini receives your message and earlier messages in the chat. DarkMatter asks for your permission before the first message to each service. API keys and connection keys are stored in the macOS Keychain.

## Build from source

```bash
cd DarkMatterApp && swift build && swift test
```

`./package-app.sh` packages the app with the Splash engine from your installed `Splash.app` and installs it in `/Applications`, replacing the copy there. `./package-app.sh <folder>` only makes the ZIP.

## License

Apache License 2.0. DarkMatter uses [Splash](https://github.com/incoai/splash) by Inco AI as its engine. See [CREDITS.md](CREDITS.md) and [NOTICE](NOTICE).

---

## Español

**DarkMatter es un agente de IA local, gratuito y de código abierto para Mac con Apple Silicon.** Usa modelos como Qwen4 en tu propia Mac, trabaja con los archivos de tu proyecto, ejecuta comandos con tu permiso, busca en la web, crea PDF y se conecta a otras herramientas con MCP.

- **Para estudiar:** tarjetas con repaso espaciado, exámenes de práctica, tutor, plan de estudio y revisión de ensayos a partir de tus PDF, diapositivas y documentos de Word.
- **Para empezar:** elige Chat para preguntas o Trabajo para tareas con su propio proyecto, y en Trabajo sigue con un clic los proyectos sin terminar.
- **Imágenes (beta):** crea imágenes o edita tus fotos con palabras, en tu Mac.
- **Para programar:** comprueba su trabajo con tus comandos, usa skills, recuerda datos entre chats y ejecuta tareas programadas.

- **Próximamente, DarkMatter para iPhone:** sigue tus chats, aprueba acciones con Face ID y pausa o detén tareas de tu Mac, con cifrado de extremo a extremo. Está en desarrollo y todavía no está disponible.
- **Requisitos:** Mac con Apple Silicon (M3 o posterior), macOS 26.4 o posterior y 16 GB de memoria recomendados para Qwen4.
- **Instalar:** descarga el ZIP de [Releases](https://github.com/ricaan/DarkMatter/releases/latest), descomprímelo y mueve `DarkMatter.app` a Aplicaciones. La primera vez, macOS la bloquea porque no está notarizada: ve a **Ajustes del Sistema → Privacidad y seguridad** y haz clic en **Abrir de todos modos**.
- **Privacidad:** en modo local, tus chats y archivos se quedan en tu Mac. La búsqueda web, las conexiones, las descargas y los modos en la nube usan internet. Lee la [auditoría de privacidad (PDF)](https://andersslabs.com/assets/docs/darkmatter-auditoria-de-privacidad-es.pdf) y la [guía de funciones (PDF)](https://andersslabs.com/assets/docs/darkmatter-funciones-es.pdf).

Más información en [andersslabs.com](https://andersslabs.com/es/apps/darkmatter/).
