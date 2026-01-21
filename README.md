# ElMUD

Accessible MUD client with Emacspeak integration and soundpack support.

## Requirements

- Emacs
- Emacspeak
- SoX (`play`)
- Git (for automatic soundpack downloads, optional if you use zip fallback)

## Install

1) Put `elmud.el` and `emacspeak-elmud.el` in a directory.
2) Run:

```bash
./install-elmud.sh
```

The installer will:
- copy files into a user Emacs lisp directory
- add a setup block to your Emacs init file
- try to detect Emacspeak from env vars or common locations

## Run

Start Emacs and run:

```elisp
M-x elmud
```

## Optional overrides

- `ELMUD_INSTALL_DIR`: custom install directory
- `ELMUD_INIT`: custom init file
- `EMACSPEAK_DIR` / `EMACSPEAK_DIRECTORY`: Emacspeak install location
