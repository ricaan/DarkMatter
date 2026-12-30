# DarkMatter

Workspace agéntico nativo para macOS (SwiftUI) construido sobre el motor local **Splash** y con soporte opcional de modo **Híbrido** en la nube con **Gemini**.

---

## Requisitos del sistema (v3.2.0)

* **Arquitectura:** Apple Silicon (**ARM64**)
* **Sistema operativo:** **macOS 15.0** o superior
* **Runtime incluido:** DarkMatter empaqueta su propio runtime de **Splash** y **Python 3.13** integrado dentro de `DarkMatter.app`.
* **Fallback externo:** Si no encuentra el motor en sus propios recursos, recurre a una instalación externa de Splash cuando corresponda.
* **Tamaño aproximado:** **414 MB** (`DarkMatter.app`).
* **Modelos:** Los modelos de lenguaje se descargan o importan por separado (no están incluidos en la app).

---

## Instalación y aviso de Gatekeeper

Esta versión **no está firmada con Apple Developer ID ni notarizada**. Al abrir `DarkMatter.app` por primera vez, macOS Gatekeeper puede mostrar una advertencia o impedir su ejecución.

Para abrirla usando los controles normales de macOS (sin desactivar Gatekeeper globalmente):

1. Descarga `DarkMatter-v3.2.0-macos-arm64.zip` desde la sección de **Releases** y descomprímelo.
2. Verifica opcionalmente la integridad del archivo:
   `shasum -a 256 -c DarkMatter-v3.2.0-macos-arm64.zip.sha256`
3. Intenta abrir `DarkMatter.app` normalmente.
4. Si macOS la bloquea, ve a **Configuración del Sistema → Privacidad y seguridad**.
5. En la parte inferior, junto al aviso de `DarkMatter`, haz clic en **Abrir de todos modos**.

---

## Arquitectura

* **App nativa (`DarkMatterApp/`):** Interfaz SwiftUI con generación en segundo plano por conversación (`ChatGenerationCoordinator`).
* **Motor local (`EngineManager`, `SplashCatalog`, `SplashUpdater`):** Prioriza el runtime **Splash** incluido dentro del paquete de la app, con fallback a instalación externa.
* **Modo Híbrido (`GeminiCloudClient`):** Usa **Gemini** (`gemini-3.5-flash-lite` y selector desplegable en Settings) para respuestas rápidas y delega automáticamente al agente local cuando se requiere acceso a archivos o Terminal. Al retomar Gemini o cambiar de modo, `EngineManager.stopEngine()` apaga el motor local.
* **Almacenamiento local:** Las preferencias y la clave API de Gemini se guardan en `UserDefaults` para evitar avisos repetitivos de Keychain en builds locales.

---

## Compilación y desarrollo

* **Pruebas:** `cd DarkMatterApp && swift test --disable-sandbox`
* **Build de distribución:** `./build-release.sh` (compila en Release, empaqueta `DarkMatter.app` en `dist/` integrando Splash, genera el `.zip` y calcula su `SHA-256`).

---

## Dependencias y licencias

* **Splash / Python 3.13:** Incluidos como runtime local dentro del paquete de distribución.
* **Gemini API (opcional):** Requiere clave API propia del usuario.
