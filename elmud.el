;;; elmud.el --- Emacs MUD Client -*- lexical-binding: t; -*-
;;
;; Copyright (C) 2025
;; Author: Devin Prater
;; Keywords: games, comm, mud
;; Package-Requires: ((emacs "29.1"))
;; Version: 1.1
;; URL: https://github.com/tvraman/emacspeak

;;; Commentary:
;;
;; ElMUD is an accessible MUD client for Emacs with full Emacspeak integration.
;; Features:
;; - Built-in list of accessible MUDs for blind users
;; - Full telnet protocol support (IAC, MTTS, GMCP, MNES)
;; - Screen reader announcement via MTTS bit 64
;; - ANSI color support with font-lock faces
;; - ASCII art filtering for cleaner screen reader output
;; - Speech queuing (doesn't interrupt ongoing speech)
;;
;; Usage:
;;   M-x elmud - Select from predefined MUDs or create new connection
;;   C-x k    - Kill buffer closes connection

;;; Code:

(require 'cl-lib)
(require 'ansi-color)
(require 'json)
(require 'ring)
(require 'subr-x)

(declare-function customize-save-variable "cus-edit" (symbol value))

;;;  Customization Group

(defgroup elmud nil
  "Emacs MUD Client."
  :group 'applications
  :prefix "elmud-")

;;;  MUD Definition Structure

(cl-defstruct (elmud-mud
               (:constructor elmud-mud-create)
               (:copier nil))
  "Structure representing a MUD connection definition."
  name        ; Display name (string)
  host        ; Hostname (string)
  port        ; Port number (integer)
  tls         ; Use TLS connection (boolean)
  description ; Brief description (string)
  notes       ; Additional notes (string)
  soundpack)  ; Soundpack identifier symbol, or nil

;;;  Trigger Definition Structure

(cl-defstruct (elmud-trigger
               (:constructor elmud-trigger-create)
               (:copier nil))
  "Structure representing an output trigger."
  pattern     ; Match pattern (regexp string)
  action      ; Action symbol: gag or sound
  sound       ; Sound symbol for action sound
  speak-mode) ; Speak mode: none, rest, or line

(cl-defstruct (elmud-msdp-trigger
               (:constructor elmud-msdp-trigger-create)
               (:copier nil))
  "Structure representing an MSDP trigger."
  var            ; MSDP variable name (string)
  op             ; Comparison operator symbol
  value          ; Value for comparison (string or number)
  sound          ; Sound symbol or list of symbols
  sound-template) ; Relative path template string with %s placeholder

;;;  Predefined Accessible MUDs

(defcustom elmud-mud-list
  (list
   (elmud-mud-create
    :name "Alter Aeon"
   :host "alteraeon.com"
   :port 3010
   :tls nil
   :description "Fantasy MUD with screen reader support"
   :notes "Use port 3000 for full output, 3010 for less spam"
   :soundpack 'alter-aeon)
   (elmud-mud-create
    :name "Cosmic Rage"
    :host "cosmicrage.nathantech.net"
    :port 7777
    :tls nil
    :description "Sci-fi MUD built for accessibility"
    :notes nil)
   (elmud-mud-create
    :name "Erion MUD"
   :host "erionmud.com"
   :port 1234
   :tls nil
   :description "Accessible fantasy MUD"
   :notes nil
   :soundpack 'erion)
   (elmud-mud-create
    :name "Miriani"
    :host "toastsoft.net"
    :port 1234
    :tls nil
    :description "Sci-fi MUD with rich storytelling"
    :notes "TLS available on port 1443")
   (elmud-mud-create
    :name "Miriani (TLS)"
    :host "toastsoft.net"
    :port 1443
    :tls t
    :description "Miriani with TLS encryption"
    :notes nil)
   (elmud-mud-create
    :name "Materia Magica"
    :host "materiamagica.com"
    :port 4000
    :tls nil
    :description "Classic accessible fantasy MUD"
    :notes nil)
   (elmud-mud-create
    :name "COGG"
    :host "cogg.contrarium.net"
    :port 4001
    :tls nil
    :description "Roleplay-focused accessible MUD"
    :notes nil)
   (elmud-mud-create
    :name "4Dimensions"
    :host "4dimensions.org"
    :port 6000
    :tls nil
    :description "Time-traveling fantasy MUD"
    :notes nil)
   (elmud-mud-create
    :name "EmpireMUD"
    :host "empiremud.net"
    :port 4000
    :tls nil
    :description "Empire building MUD"
    :notes nil)
   (elmud-mud-create
    :name "Wayfar 1444"
    :host "wayfar1444.com"
    :port 7777
    :tls nil
    :description "Space colonization MUD"
    :notes nil)
   (elmud-mud-create
    :name "Legends of the Jedi"
    :host "legendsofthejedi.com"
    :port 5656
    :tls nil
    :description "Star Wars RP with accessibility improvements"
    :notes nil)
   (elmud-mud-create
    :name "Aardwolf"
    :host "aardmud.org"
    :port 4000
    :tls nil
    :description "Large community, GMCP support"
    :notes nil)
   (elmud-mud-create
    :name "Discworld"
    :host "discworld.starturtle.net"
    :port 4242
    :tls nil
    :description "Wayfinders accessibility club"
    :notes "TLS available on port 4245"))
  "List of predefined accessible MUD definitions."
  :type '(repeat sexp)
  :group 'elmud)

;;;  Configuration Options

(defcustom elmud-announce-screen-reader t
  "When non-nil, announce screen reader usage via MTTS protocol.
This sets bit 64 in the MTTS bitvector, which tells MUDs that a
screen reader is in use. Some MUDs will optimize their output
accordingly (e.g., reducing ASCII art)."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-filter-ascii-art t
  "When non-nil, filter ASCII art patterns from output."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-ascii-art-patterns
  '(;; Lines with mostly box-drawing characters
    "^[│┃─━┌┐└┘├┤┬┴┼╭╮╯╰║═╔╗╚╝╠╣╦╩╬|\\-+_=]{4,}$"
    ;; Lines with repeated decorative chars
    "^[*#=~\\-_<>]{5,}$"
    ;; Lines that are just spaces and box chars
    "^[ │┃|]+$")
  "Regular expressions matching ASCII art lines to filter.
Each pattern is matched against individual lines of output."
  :type '(repeat regexp)
  :group 'elmud)

(defcustom elmud-input-ring-size 100
  "Size of input history ring."
  :type 'integer
  :group 'elmud)

(defcustom elmud-prompt-string "> "
  "Prompt string displayed for input."
  :type 'string
  :group 'elmud)

(defcustom elmud-password-prompt-regexp "\\`password\\b"
  "Regular expression used to detect password prompts."
  :type 'regexp
  :group 'elmud)

(defcustom elmud-password-prompt-suffix-regexp "[:?>] *\\'"
  "Regular expression that should match the end of a password prompt line."
  :type 'regexp
  :group 'elmud)

(defcustom elmud-auto-password-prompt t
  "When non-nil, prompt for passwords automatically."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-trigger-append t
  "When non-nil, append new triggers to the end of the trigger list.
When nil, new triggers are prepended and take precedence."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-trigger-save-on-change t
  "When non-nil, save triggers to the customize file when changed."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-trigger-store nil
  "Stored triggers keyed by MUD identity.
Each entry is (KEY . TRIGGERS) where TRIGGERS is a list of plists
with :pattern, :action, and :sound."
  :type '(alist :key-type string :value-type (repeat sexp))
  :group 'elmud)

(defcustom elmud-msdp-trigger-store nil
  "Stored MSDP triggers keyed by MUD identity.
Each entry is (KEY . TRIGGERS) where TRIGGERS is a list of plists
with :var, :op, :value, :sound, and :sound-template."
  :type '(alist :key-type string :value-type (repeat sexp))
  :group 'elmud)

(defcustom elmud-msdp-report-store nil
  "Stored MSDP report variable lists keyed by MUD identity."
  :type '(alist :key-type string :value-type (repeat string))
  :group 'elmud)

(defcustom elmud-soundpack-mushclient-xml nil
  "Path to a Mushclient plugin XML file containing sound triggers."
  :type '(choice (const :tag "Not set" nil) file)
  :group 'elmud)

(defcustom elmud-soundpack-sounds-dir nil
  "Directory containing soundpack audio files."
  :type '(choice (const :tag "Not set" nil) directory)
  :group 'elmud)

(defcustom elmud-soundpack-auto-setup t
  "When non-nil, set up known soundpacks automatically."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-soundpack-auto-update nil
  "When non-nil, update soundpack repositories when present."
  :type 'boolean
  :group 'elmud)

(defcustom elmud-soundpack-base-directory
  (locate-user-emacs-file "elmud/soundpacks/")
  "Base directory for cloned soundpacks."
  :type 'directory
  :group 'elmud)

(defcustom elmud-soundpack-erion-repo
  "https://gitlab.com/erion1/soundpack.git"
  "Git repository for the Erion soundpack."
  :type 'string
  :group 'elmud)

(defcustom elmud-soundpack-alter-aeon-installer nil
  "Path to the Alter Aeon Mush-Z installer."
  :type '(choice (const :tag "Not set" nil) file)
  :group 'elmud)

(defcustom elmud-soundpack-alter-aeon-repo nil
  "Git repository for the Alter Aeon soundpack."
  :type '(choice (const :tag "Not set" nil) string)
  :group 'elmud)

(defvar elmud--soundpack-pending-sounds nil
  "List of (SYMBOL . FILE) sound mappings pending Emacspeak load.")

(defvar elmud--soundpack-sound-cache (make-hash-table :test 'equal)
  "Cache of soundpack relative paths to symbols.")

(make-variable-buffer-local 'elmud-soundpack-mushclient-xml)
(make-variable-buffer-local 'elmud-soundpack-sounds-dir)

(defcustom elmud-coding-system 'utf-8
  "Coding system used for MUD input and output."
  :type 'coding-system
  :group 'elmud)

(defcustom elmud-terminal-width 80
  "Default terminal width for NAWS negotiation."
  :type 'integer
  :group 'elmud)

(defcustom elmud-terminal-height 24
  "Default terminal height for NAWS negotiation."
  :type 'integer
  :group 'elmud)

(defcustom elmud-client-name "ELMUD"
  "Client name reported to MUD servers."
  :type 'string
  :group 'elmud)

(defcustom elmud-client-version "1.0"
  "Client version reported to MUD servers."
  :type 'string
  :group 'elmud)

;;;  Telnet Protocol Constants

(defconst elmud-telnet-IAC 255 "Interpret As Command.")
(defconst elmud-telnet-DONT 254 "Don't do option.")
(defconst elmud-telnet-DO 253 "Do option.")
(defconst elmud-telnet-WONT 252 "Won't do option.")
(defconst elmud-telnet-WILL 251 "Will do option.")
(defconst elmud-telnet-SB 250 "Subnegotiation Begin.")
(defconst elmud-telnet-GA 249 "Go Ahead.")
(defconst elmud-telnet-SE 240 "Subnegotiation End.")
(defconst elmud-telnet-NOP 241 "No Operation.")

;; Telnet options
(defconst elmud-telnet-OPT-ECHO 1 "Echo option.")
(defconst elmud-telnet-OPT-SGA 3 "Suppress Go Ahead.")
(defconst elmud-telnet-OPT-TTYPE 24 "Terminal Type.")
(defconst elmud-telnet-OPT-NAWS 31 "Negotiate About Window Size.")
(defconst elmud-telnet-OPT-NEW-ENVIRON 39 "New Environment Option.")
(defconst elmud-telnet-OPT-CHARSET 42 "Character Set.")
(defconst elmud-telnet-OPT-MSDP 69 "Mud Server Data Protocol.")
(defconst elmud-telnet-OPT-GMCP 201 "Generic MUD Communication Protocol.")

;; MSDP tokens
(defconst elmud-msdp-VAR 1 "MSDP variable token.")
(defconst elmud-msdp-VAL 2 "MSDP value token.")
(defconst elmud-msdp-TABLE-OPEN 3 "MSDP table open token.")
(defconst elmud-msdp-TABLE-CLOSE 4 "MSDP table close token.")
(defconst elmud-msdp-ARRAY-OPEN 5 "MSDP array open token.")
(defconst elmud-msdp-ARRAY-CLOSE 6 "MSDP array close token.")
(defconst elmud--msdp-special-bytes
  (list 0 elmud-msdp-VAR elmud-msdp-VAL
        elmud-msdp-TABLE-OPEN elmud-msdp-TABLE-CLOSE
        elmud-msdp-ARRAY-OPEN elmud-msdp-ARRAY-CLOSE)
  "Bytes that delimit MSDP values.")

;; TTYPE subnegotiation
(defconst elmud-telnet-TTYPE-IS 0 "TTYPE IS response.")
(defconst elmud-telnet-TTYPE-SEND 1 "TTYPE SEND request.")

;; MTTS flags
(defconst elmud-mtts-ANSI 1 "Supports ANSI colors.")
(defconst elmud-mtts-VT100 2 "VT100 terminal.")
(defconst elmud-mtts-UTF8 4 "Supports UTF-8.")
(defconst elmud-mtts-256-COLORS 8 "Supports 256 colors.")
(defconst elmud-mtts-MOUSE 16 "Mouse tracking.")
(defconst elmud-mtts-OSC-PALETTE 32 "OSC color palette.")
(defconst elmud-mtts-SCREEN-READER 64 "Screen reader in use.")
(defconst elmud-mtts-PROXY 128 "Connected via proxy.")
(defconst elmud-mtts-TRUECOLOR 256 "Supports truecolor.")

;;;  Buffer-local Variables

(defvar-local elmud-process nil
  "Network process for this MUD connection.")

(defvar-local elmud-mud-info nil
  "MUD definition struct for this connection.")

(defvar-local elmud-input-ring nil
  "Ring buffer for input history.")

(defvar-local elmud-input-ring-index 0
  "Current position in input history ring.")

(defvar-local elmud-input-start nil
  "Marker for start of current input line.")

;; Telnet state
(defvar-local elmud-telnet-state 'normal
  "Current telnet parser state: normal, iac, command, subneg, subneg-iac.")

(defvar-local elmud-telnet-command nil
  "Current telnet command being processed.")

(defvar-local elmud-telnet-subneg-buffer nil
  "Buffer for subnegotiation data.")

(defvar-local elmud-ttype-count 0
  "Number of TTYPE requests received (for MTTS negotiation).")

;; GMCP state
(defvar-local elmud-gmcp-enabled nil
  "Non-nil if GMCP is enabled for this connection.")

(defvar-local elmud-gmcp-data nil
  "Hash table storing GMCP data received from server.")

;; MSDP state
(defvar-local elmud-msdp-enabled nil
  "Non-nil if MSDP is enabled for this connection.")

(defvar-local elmud-msdp-data nil
  "Hash table storing MSDP data received from server.")

(defvar-local elmud-msdp-triggers nil
  "List of MSDP triggers active in this buffer.")

(defvar-local elmud-msdp-report-variables nil
  "List of MSDP variables requested for this buffer.")

;; Trigger state
(defvar-local elmud-triggers nil
  "List of triggers active in this buffer.")

;; Password prompt state
(defvar-local elmud--password-pending nil
  "Non-nil when the next input should be read as a password.")

(defvar-local elmud--password-timer nil
  "Timer used to schedule password prompting.")

;;;  Hooks

(defvar elmud-output-hook nil
  "Hook run when MUD output is received.
Called with the filtered OUTPUT string as argument.
Used by emacspeak-elmud for speech integration.")

(defvar elmud-disconnect-hook nil
  "Hook run when MUD connection state changes.
Called with EVENT string describing the state change.")

(defvar elmud-gmcp-hook nil
  "Hook run when GMCP data is received.
Called with PACKAGE (string) and DATA (parsed JSON) arguments.")

(defvar elmud-trigger-hook nil
  "Hook run when a trigger fires.
Called with TRIGGER (struct) as argument.")

(defvar elmud-msdp-hook nil
  "Hook run when MSDP data is received.
Called with UPDATES (alist) and CHANGED (alist) arguments.")

(defvar elmud-msdp-trigger-hook nil
  "Hook run when an MSDP trigger fires.
Called with TRIGGER and SOUND arguments.")

;;;  Faces

(defface elmud-prompt-face
  '((t :foreground "cyan" :weight bold))
  "Face for MUD prompts."
  :group 'elmud)

(defface elmud-system-face
  '((t :foreground "yellow"))
  "Face for system messages."
  :group 'elmud)

(defface elmud-error-face
  '((t :foreground "red" :weight bold))
  "Face for error messages."
  :group 'elmud)

(defface elmud-input-face
  '((t :foreground "green"))
  "Face for user input."
  :group 'elmud)

;;;  Connection Management

(defvar elmud-connections nil
  "Alist of active MUD connections: ((buffer . process) ...).")

(defun elmud--ensure-input-marker ()
  "Ensure `elmud-input-start' is a live marker."
  (unless (markerp elmud-input-start)
    (setq elmud-input-start (make-marker)))
  (when (null (marker-position elmud-input-start))
    (set-marker elmud-input-start (point-max)))
  (set-marker-insertion-type elmud-input-start nil)
  elmud-input-start)

(defun elmud--insert-prompt ()
  "Insert a prompt at the end of the buffer and set input markers."
  (let ((inhibit-read-only t))
    (goto-char (point-max))
    (let ((prompt-start (point)))
      (insert elmud-prompt-string)
      (add-text-properties
       prompt-start (point)
       '(face elmud-prompt-face
              read-only t
              rear-nonsticky (read-only face)))
      (elmud--ensure-input-marker)
      (set-marker elmud-input-start (point))
      (when (and elmud-process (process-live-p elmud-process))
        (set-marker (process-mark elmud-process) prompt-start)
        (set-marker-insertion-type (process-mark elmud-process) nil))
      (goto-char (point-max)))))

(defun elmud--encode-string (string)
  "Encode STRING for sending to the MUD process."
  (encode-coding-string string elmud-coding-system))

(defun elmud--decode-string (string)
  "Decode STRING received from the MUD process."
  (decode-coding-string string elmud-coding-system))

(defun elmud--normalize-output (text)
  "Normalize line endings in TEXT."
  (replace-regexp-in-string "\r\n?" "\n" text))

(defun elmud--maybe-ensure-trailing-newline (text had-trailing-newline)
  "Ensure TEXT ends with a newline when HAD-TRAILING-NEWLINE is non-nil."
  (if (and had-trailing-newline
           (not (string-empty-p text))
           (not (string-suffix-p "\n" text)))
      (concat text "\n")
    text))

(defun elmud--password-prompt-detected-p (text)
  "Return non-nil if TEXT looks like a password prompt."
  (let* ((case-fold-search t)
         (line (string-trim (elmud--line-for-match text))))
    (and (string-match-p elmud-password-prompt-regexp line)
         (string-match-p elmud-password-prompt-suffix-regexp line)
         (not (string-match-p "'" line)))))

(defun elmud--schedule-password-prompt ()
  "Schedule a password prompt if configured."
  (when (and elmud-auto-password-prompt
             (null elmud--password-timer))
    (setq elmud--password-timer
          (run-at-time 0 nil #'elmud-read-password (current-buffer)))))

(defun elmud-read-password (&optional buffer)
  "Prompt for a password and send it without echoing in the buffer."
  (interactive)
  (let ((buf (or buffer (current-buffer))))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (setq elmud--password-pending nil)
        (when (timerp elmud--password-timer)
          (cancel-timer elmud--password-timer))
        (setq elmud--password-timer nil)
        (let ((password (read-passwd "MUD Password: ")))
          (elmud-send password))
        (let ((inhibit-read-only t)
              (start (or elmud-input-start (point-max))))
          (delete-region start (point-max))
          (insert "\n")
          (elmud--insert-prompt))))))

(defun elmud--mud-key (mud)
  "Return a stable key string for MUD."
  (format "%s:%s:%s"
          (elmud-mud-host mud)
          (elmud-mud-port mud)
          (if (elmud-mud-tls mud) "tls" "plain")))

(defun elmud--trigger->plist (trigger)
  "Convert TRIGGER struct to a plist for persistence."
  (list :pattern (elmud-trigger-pattern trigger)
        :action (elmud-trigger-action trigger)
        :sound (elmud-trigger-sound trigger)
        :speak-mode (elmud-trigger-speak-mode trigger)))

(defun elmud--plist->trigger (plist)
  "Convert PLIST to a trigger struct."
  (let* ((pattern (plist-get plist :pattern))
         (action (plist-get plist :action))
         (sound (plist-get plist :sound))
         (speak-mode (or (plist-get plist :speak-mode)
                         (when (plist-get plist :show-rest) 'rest)
                         'none))
         (action (if (stringp action) (intern action) action))
         (sound (cond
                 ((stringp sound) (intern sound))
                 ((and (listp sound) (cl-every #'stringp sound))
                  (mapcar #'intern sound))
                 (t sound)))
         (speak-mode (if (stringp speak-mode) (intern speak-mode) speak-mode)))
    (elmud-trigger-create
     :pattern pattern
     :action action
     :sound sound
     :speak-mode speak-mode)))

(defun elmud--set-trigger-store (key triggers)
  "Persist TRIGGERS for KEY in `elmud-trigger-store'."
  (setq elmud-trigger-store
        (cl-remove-if (lambda (entry) (string= (car entry) key))
                      elmud-trigger-store))
  (when triggers
    (push (cons key triggers) elmud-trigger-store))
  (when elmud-trigger-save-on-change
    (customize-save-variable 'elmud-trigger-store elmud-trigger-store)))

(defun elmud--persist-triggers ()
  "Save buffer-local triggers for the current MUD."
  (when elmud-mud-info
    (let* ((key (elmud--mud-key elmud-mud-info))
           (stored (mapcar #'elmud--trigger->plist elmud-triggers)))
      (elmud--set-trigger-store key stored))))

(defun elmud--load-triggers ()
  "Load triggers for the current MUD into this buffer."
  (when elmud-mud-info
    (let* ((key (elmud--mud-key elmud-mud-info))
           (entry (assoc key elmud-trigger-store)))
      (setq elmud-triggers
            (when entry
              (mapcar #'elmud--plist->trigger (cdr entry)))))))

(defun elmud--msdp-trigger->plist (trigger)
  "Convert MSDP TRIGGER struct to a plist for persistence."
  (list :var (elmud-msdp-trigger-var trigger)
        :op (elmud-msdp-trigger-op trigger)
        :value (elmud-msdp-trigger-value trigger)
        :sound (elmud-msdp-trigger-sound trigger)
        :sound-template (elmud-msdp-trigger-sound-template trigger)))

(defun elmud--plist->msdp-trigger (plist)
  "Convert PLIST to an MSDP trigger struct."
  (let* ((var (plist-get plist :var))
         (op (plist-get plist :op))
         (value (plist-get plist :value))
         (sound (plist-get plist :sound))
         (template (plist-get plist :sound-template))
         (op (if (stringp op) (intern op) op))
         (sound (cond
                 ((stringp sound) (intern sound))
                 ((and (listp sound) (cl-every #'stringp sound))
                  (mapcar #'intern sound))
                 (t sound))))
    (elmud-msdp-trigger-create
     :var var
     :op op
     :value value
     :sound sound
     :sound-template template)))

(defun elmud--set-msdp-trigger-store (key triggers)
  "Persist MSDP TRIGGERS for KEY in `elmud-msdp-trigger-store'."
  (setq elmud-msdp-trigger-store
        (cl-remove-if (lambda (entry) (string= (car entry) key))
                      elmud-msdp-trigger-store))
  (when triggers
    (push (cons key triggers) elmud-msdp-trigger-store))
  (when elmud-trigger-save-on-change
    (customize-save-variable 'elmud-msdp-trigger-store
                             elmud-msdp-trigger-store)))

(defun elmud--set-msdp-report-store (key variables)
  "Persist MSDP VARIABLES for KEY in `elmud-msdp-report-store'."
  (setq elmud-msdp-report-store
        (cl-remove-if (lambda (entry) (string= (car entry) key))
                      elmud-msdp-report-store))
  (when variables
    (push (cons key variables) elmud-msdp-report-store))
  (when elmud-trigger-save-on-change
    (customize-save-variable 'elmud-msdp-report-store
                             elmud-msdp-report-store)))

(defun elmud--persist-msdp-triggers ()
  "Save buffer-local MSDP triggers for the current MUD."
  (when elmud-mud-info
    (let* ((key (elmud--mud-key elmud-mud-info))
           (stored (mapcar #'elmud--msdp-trigger->plist elmud-msdp-triggers)))
      (elmud--set-msdp-trigger-store key stored))))

(defun elmud--persist-msdp-reports ()
  "Save buffer-local MSDP report variables for the current MUD."
  (when elmud-mud-info
    (let ((key (elmud--mud-key elmud-mud-info)))
      (elmud--set-msdp-report-store key elmud-msdp-report-variables))))

(defun elmud--load-msdp-triggers ()
  "Load MSDP triggers for the current MUD into this buffer."
  (when elmud-mud-info
    (let* ((key (elmud--mud-key elmud-mud-info))
           (entry (assoc key elmud-msdp-trigger-store)))
      (setq elmud-msdp-triggers
            (when entry
              (mapcar #'elmud--plist->msdp-trigger (cdr entry)))))))

(defun elmud--load-msdp-reports ()
  "Load MSDP report variables for the current MUD into this buffer."
  (when elmud-mud-info
    (let* ((key (elmud--mud-key elmud-mud-info))
           (entry (assoc key elmud-msdp-report-store)))
      (setq elmud-msdp-report-variables (cdr entry)))))

(defun elmud--line-for-match (line)
  "Return LINE normalized for trigger matching."
  (if (string-match-p ansi-color-control-seq-regexp line)
      (ansi-color-filter-apply line)
    line))

(defun elmud--ansi-visible-index->raw-index (line visible-index &optional include-trailing-ansi)
  "Map VISIBLE-INDEX in LINE (with ANSI codes) to raw string index.
When INCLUDE-TRAILING-ANSI is non-nil, include any ANSI sequences that
immediately follow the visible position."
  (let ((i 0)
        (visible 0)
        (len (length line)))
    (while (and (< i len) (< visible visible-index))
      (let ((next-ansi (string-match ansi-color-control-seq-regexp line i)))
        (if (and next-ansi (= next-ansi i))
            (setq i (match-end 0))
          (setq i (1+ i))
          (setq visible (1+ visible)))))
    (when include-trailing-ansi
      (while (and (< i len)
                  (let ((next-ansi (string-match ansi-color-control-seq-regexp line i)))
                    (and next-ansi (= next-ansi i))))
        (setq i (match-end 0))))
    i))

(defun elmud--apply-triggers (text)
  "Apply triggers to TEXT, returning (FILTERED . TRIGGERS-FIRED)."
  (if (null elmud-triggers)
      (cons text nil)
    (let ((lines (split-string text "\n" nil))
          (kept nil)
          (fired nil))
      (dolist (line lines)
        (let* ((match-line (elmud--line-for-match line))
               (matched nil)
               (match-end nil))
          (catch 'elmud-trigger-match
            (dolist (trigger elmud-triggers)
              (let ((pattern (elmud-trigger-pattern trigger)))
                (condition-case err
                    (when (string-match pattern match-line)
                      (setq matched trigger)
                      (setq match-end (match-end 0))
                      (throw 'elmud-trigger-match t))
                  (invalid-regexp
                   ;; Skip triggers with invalid regex patterns
                   nil)))))
          (cond
           ((null matched)
            (push line kept))
           ((eq (elmud-trigger-action matched) 'sound)
            (pcase (elmud-trigger-speak-mode matched)
              ('line
               (push line kept))
              ('rest
               (when match-end
                 (let* ((remainder
                         (if (and (string= match-line line)
                                  (<= match-end (length line)))
                             (substring line match-end)
                           (let ((raw-index
                                  (elmud--ansi-visible-index->raw-index
                                   line match-end t)))
                             (substring line raw-index)))))
                   (when (not (string-empty-p remainder))
                     (push remainder kept))))))
            (push matched fired))
           ((eq (elmud-trigger-action matched) 'gag)
            (push matched fired))
           (t
            (push line kept)))))
      (cons (mapconcat #'identity (nreverse kept) "\n")
            (nreverse fired)))))

(defun elmud--fire-triggers (triggers)
  "Run `elmud-trigger-hook' for TRIGGERS."
  (dolist (trigger triggers)
    (run-hook-with-args 'elmud-trigger-hook trigger)))

(defun elmud--msdp-coerce-number (value)
  "Convert VALUE to a number when it looks numeric."
  (if (and (stringp value)
           (string-match-p "\\`[0-9]+\\(?:\\.[0-9]+\\)?\\'" value))
      (string-to-number value)
    value))

(defun elmud--msdp-trigger-equal-p (left right)
  "Return non-nil when LEFT and RIGHT MSDP triggers are equivalent."
  (and (equal (elmud-msdp-trigger-var left) (elmud-msdp-trigger-var right))
       (eq (elmud-msdp-trigger-op left) (elmud-msdp-trigger-op right))
       (equal (elmud-msdp-trigger-value left) (elmud-msdp-trigger-value right))
       (equal (elmud-msdp-trigger-sound left) (elmud-msdp-trigger-sound right))
       (equal (elmud-msdp-trigger-sound-template left)
              (elmud-msdp-trigger-sound-template right))))

(defun elmud--msdp-trigger-match-p (trigger value)
  "Return non-nil when TRIGGER matches VALUE."
  (let* ((op (elmud-msdp-trigger-op trigger))
         (expected (elmud-msdp-trigger-value trigger))
         (actual (elmud--msdp-coerce-number value))
         (expected (elmud--msdp-coerce-number expected)))
    (pcase op
      ('any t)
      ('eq (equal actual expected))
      ('ne (not (equal actual expected)))
      ('gt (and (numberp actual) (numberp expected) (> actual expected)))
      ('ge (and (numberp actual) (numberp expected) (>= actual expected)))
      ('lt (and (numberp actual) (numberp expected) (< actual expected)))
      ('le (and (numberp actual) (numberp expected) (<= actual expected)))
      (_ nil))))

(defun elmud--msdp-trigger-sound-for-value (trigger value)
  "Return a sound spec for TRIGGER given VALUE."
  (let ((template (elmud-msdp-trigger-sound-template trigger))
        (sound (elmud-msdp-trigger-sound trigger)))
    (cond
     (template
      (let* ((relative (format template value))
             (sounds-dir (or elmud-soundpack-sounds-dir ""))
             (full (expand-file-name relative sounds-dir)))
        (when (file-exists-p full)
          (elmud--soundpack-register-sound relative full))))
     (t sound))))

(defun elmud--fire-msdp-triggers (trigger sound)
  "Run `elmud-msdp-trigger-hook' for TRIGGER with SOUND."
  (run-hook-with-args 'elmud-msdp-trigger-hook trigger sound))

(defun elmud--apply-msdp-triggers (updates changed)
  "Apply MSDP triggers for UPDATED values in CHANGED."
  (dolist (pair changed)
    (let ((var (car pair))
          (value (cdr pair)))
      (dolist (trigger elmud-msdp-triggers)
        (when (and (string= (elmud-msdp-trigger-var trigger) var)
                   (elmud--msdp-trigger-match-p trigger value))
          (let ((sound (elmud--msdp-trigger-sound-for-value trigger value)))
            (when sound
              (elmud--fire-msdp-triggers trigger sound))))))))

(defun elmud--msdp-read-string (data start)
  "Read MSDP string from DATA starting at START."
  (let ((i start)
        (len (length data)))
    (while (and (< i len)
                (not (memq (aref data i) elmud--msdp-special-bytes)))
      (setq i (1+ i)))
    (cons (elmud--decode-string (substring data start i)) i)))

(defun elmud--msdp-read-value (data start)
  "Read MSDP value from DATA starting at START."
  (let ((byte (aref data start)))
    (cond
     ((= byte elmud-msdp-TABLE-OPEN)
      (elmud--msdp-read-table data (1+ start)))
     ((= byte elmud-msdp-ARRAY-OPEN)
      (elmud--msdp-read-array data (1+ start)))
     (t
      (elmud--msdp-read-string data start)))))

(defun elmud--msdp-read-table (data start)
  "Read MSDP table from DATA starting at START."
  (let ((i start)
        (len (length data))
        (table nil)
        (key nil))
    (catch 'done
      (while (< i len)
        (let ((byte (aref data i)))
          (cond
           ((= byte elmud-msdp-TABLE-CLOSE)
            (setq i (1+ i))
            (throw 'done t))
           ((= byte elmud-msdp-VAR)
            (setq i (1+ i))
            (pcase-let ((`(,parsed . ,next) (elmud--msdp-read-string data i)))
              (setq key parsed)
              (setq i next)))
           ((= byte elmud-msdp-VAL)
            (setq i (1+ i))
            (pcase-let ((`(,parsed . ,next) (elmud--msdp-read-value data i)))
              (when key
                (push (cons key parsed) table))
              (setq key nil)
              (setq i next)))
           (t
            (setq i (1+ i)))))))
    (cons (nreverse table) i)))

(defun elmud--msdp-read-array (data start)
  "Read MSDP array from DATA starting at START."
  (let ((i start)
        (len (length data))
        (items nil))
    (catch 'done
      (while (< i len)
        (let ((byte (aref data i)))
          (cond
           ((= byte elmud-msdp-ARRAY-CLOSE)
            (setq i (1+ i))
            (throw 'done t))
           ((= byte elmud-msdp-VAL)
            (setq i (1+ i))
            (pcase-let ((`(,parsed . ,next) (elmud--msdp-read-value data i)))
              (push parsed items)
              (setq i next)))
           (t
            (pcase-let ((`(,parsed . ,next) (elmud--msdp-read-value data i)))
              (push parsed items)
              (setq i next)))))))
    (cons (nreverse items) i)))

(defun elmud--msdp-parse (data)
  "Parse MSDP DATA into an alist of (VAR . VALUE)."
  (let ((i 0)
        (len (length data))
        (pairs nil)
        (key nil))
    (while (< i len)
      (let ((byte (aref data i)))
        (cond
         ((= byte elmud-msdp-VAR)
          (setq i (1+ i))
          (pcase-let ((`(,parsed . ,next) (elmud--msdp-read-string data i)))
            (setq key parsed)
            (setq i next)))
         ((= byte elmud-msdp-VAL)
          (setq i (1+ i))
          (pcase-let ((`(,parsed . ,next) (elmud--msdp-read-value data i)))
            (when key
              (push (cons key parsed) pairs))
            (setq key nil)
            (setq i next)))
         (t
          (setq i (1+ i))))))
    (nreverse pairs)))

(defun elmud-handle-msdp-data (data)
  "Handle MSDP DATA received from server."
  (let* ((parsed (elmud--msdp-parse data))
         (changed nil))
    (dolist (pair parsed)
      (let* ((key (car pair))
             (value (cdr pair))
             (old (and elmud-msdp-data (gethash key elmud-msdp-data))))
        (unless elmud-msdp-data
          (setq elmud-msdp-data (make-hash-table :test 'equal)))
        (puthash key value elmud-msdp-data)
        (unless (equal old value)
          (push pair changed))))
    (setq changed (nreverse changed))
    (when parsed
      (run-hook-with-args 'elmud-msdp-hook parsed changed)
      (when changed
        (elmud--apply-msdp-triggers parsed changed)))))

(defun elmud--available-sounds ()
  "Return a list of available sound names for completion."
  (when (boundp 'emacspeak-sounds-cache)
    (let (sounds)
      (maphash
       (lambda (k _v)
         (push (symbol-name k) sounds))
       emacspeak-sounds-cache)
      (sort sounds #'string<))))

(defun elmud--read-sound (&optional default)
  "Prompt for a sound name and return it as a symbol.
DEFAULT specifies the default sound."
  (let* ((sounds (elmud--available-sounds))
         (default-name (cond
                        ((symbolp default) (symbol-name default))
                        ((stringp default) default)
                        (t "button"))))
    (intern
     (if sounds
         (completing-read "Sound: " sounds nil t nil nil default-name)
       (read-string "Sound (symbol): " default-name)))))

(defun elmud--read-speak-mode (&optional current)
  "Prompt for a speak mode and return its symbol."
  (let* ((choices '(("don't speak" . none)
                    ("speak rest of line" . rest)
                    ("speak whole line" . line)))
         (current (if (stringp current) (intern current) current))
         (default (or current 'none))
         (default-label (car (rassoc default choices))))
    (cdr (assoc
          (completing-read "Speak output: "
                           (mapcar #'car choices)
                           nil t nil nil default-label)
          choices))))

(defun elmud--soundpack-guess-root ()
  "Return a likely Mushclient soundpack root, or nil."
  (let* ((source-file (or load-file-name buffer-file-name))
         (base (and source-file (file-name-directory source-file)))
         (candidates (list
                      ;; Relative to source file
                      (and base
                           (expand-file-name "external/soundpack/MUSHclient/worlds" base))
                      ;; Relative to current directory
                      (expand-file-name "external/soundpack/MUSHclient/worlds" default-directory)
                      ;; Common home directory patterns
                      (expand-file-name "~/Sync/elmud/external/soundpack/MUSHclient/worlds")
                      (expand-file-name "~/sync/elmud/external/soundpack/MUSHclient/worlds")
                      (expand-file-name "~/elmud/external/soundpack/MUSHclient/worlds")
                      ;; Termux storage locations
                      (expand-file-name "~/storage/shared/sync/elmud/external/soundpack/MUSHclient/worlds")
                      "/storage/emulated/0/sync/elmud/external/soundpack/MUSHclient/worlds")))
    (cl-loop for candidate in candidates
             when (and candidate (file-directory-p candidate))
             return candidate)))

(defun elmud--soundpack-default-xml ()
  "Return the default Mushclient plugin XML path, if available."
  (let ((root (elmud--soundpack-guess-root)))
    (when root
      (expand-file-name "plugins/MSDP_handler.xml" root))))

(defun elmud--soundpack-default-sounds-dir ()
  "Return the default soundpack sounds dir, if available."
  (let ((root (elmud--soundpack-guess-root)))
    (when root
      (expand-file-name "sounds" root))))

(defun elmud--soundpack-read-xml ()
  "Prompt for a Mushclient plugin XML path."
  (let* ((default (or elmud-soundpack-mushclient-xml
                      (elmud--soundpack-default-xml)))
         (dir (if default (file-name-directory default) default-directory))
         (file (read-file-name "Mushclient plugin XML: " dir default t)))
    file))

(defun elmud--soundpack-read-sounds-dir ()
  "Prompt for a soundpack sounds directory."
  (let* ((default (or elmud-soundpack-sounds-dir
                      (elmud--soundpack-default-sounds-dir)))
         (dir (or default default-directory)))
    (read-directory-name "Soundpack sounds directory: " dir default t)))

(defun elmud--soundpack-cache-put (symbol file)
  "Register SYMBOL mapped to FILE in Emacspeak's sound cache."
  (if (fboundp 'emacspeak-sounds-cache-put)
      (emacspeak-sounds-cache-put symbol file)
    (push (cons symbol file) elmud--soundpack-pending-sounds)))

(defun elmud--soundpack-sync ()
  "Register any pending soundpack sounds with Emacspeak."
  (when (fboundp 'emacspeak-sounds-cache-put)
    (dolist (entry elmud--soundpack-pending-sounds)
      (emacspeak-sounds-cache-put (car entry) (cdr entry)))
    (setq elmud--soundpack-pending-sounds nil)))

(defun elmud--soundpack-sound-symbol (relative)
  "Return a cached symbol for RELATIVE sound path."
  (or (gethash relative elmud--soundpack-sound-cache)
      (let* ((stem (file-name-sans-extension relative))
             (sanitized (replace-regexp-in-string
                         "[^a-z0-9]+" "-"
                         (downcase stem)))
             (name (replace-regexp-in-string "-+" "-" sanitized))
             (sym (intern (concat "elmud-soundpack-" name))))
        (puthash relative sym elmud--soundpack-sound-cache)
        sym)))

(defun elmud--soundpack-register-sound (relative full-path)
  "Register RELATIVE sound located at FULL-PATH and return its symbol."
  (let ((sym (elmud--soundpack-sound-symbol relative)))
    (elmud--soundpack-cache-put sym full-path)
    sym))

(defun elmud--soundpack-send-body (block)
  "Extract the send body from a Mushclient trigger BLOCK."
  (let ((start (string-match "<send>" block))
        (end (string-match "</send>" block)))
    (when (and start end)
      (substring block (+ start (length "<send>")) end))))

(defun elmud--soundpack-extract-sound-exprs (block)
  "Return sound expressions from a Mushclient trigger BLOCK."
  (let ((send (elmud--soundpack-send-body block))
        (exprs nil)
        (pos 0))
    (when send
      (while (string-match
              "\\bplay\\(?:soundloop\\|sound\\|social\\)\\s-*(\\s-*[^,]+,\\s-*\\([^)\n]+\\)"
              send pos)
        (let* ((raw (match-string 1 send))
               (expr (string-trim raw)))
          (setq expr (replace-regexp-in-string "[[:space:]]*[),].*$" "" expr))
          (push expr exprs))
        (setq pos (match-end 0))))
    (nreverse (delete-dups exprs))))

(defun elmud--soundpack-resolve-sound-expr (expr)
  "Return a list of relative sound paths resolved from EXPR."
  (let ((expr (string-trim expr)))
    (cond
     ((string-match "^\"\\([^\"]+\\)\"$" expr)
      (list (match-string 1 expr)))
     ((string-match
       (concat "^\"\\([^\"]+\\)\"\\s-*\\.\\.\\s-*math\\.random\\s-*"
               "(\\s-*\\([0-9]+\\)\\s-*,\\s-*\\([0-9]+\\)\\s-*)\\s-*"
               "\\.\\.\\s-*\"\\([^\"]+\\)\"$")
       expr)
      (let* ((prefix (match-string 1 expr))
             (start (string-to-number (match-string 2 expr)))
             (end (string-to-number (match-string 3 expr)))
             (suffix (match-string 4 expr)))
        (cl-loop for i from start to end
                 collect (format "%s%d%s" prefix i suffix))))
     (t nil))))

(defun elmud--soundpack-resolve-sounds (exprs sounds-dir)
  "Resolve EXPRS into registered sound symbols using SOUNDS-DIR."
  (let (sounds)
    (dolist (expr exprs)
      (dolist (relative (elmud--soundpack-resolve-sound-expr expr))
        (let ((full (expand-file-name relative sounds-dir)))
          (when (file-exists-p full)
            (push (elmud--soundpack-register-sound relative full) sounds)))))
    (nreverse (delete-dups sounds))))

(defun elmud--soundpack-extract-lua-sound-exprs (text)
  "Return sound expressions from Lua TEXT."
  (let ((exprs nil)
        (pos 0))
    (while (string-match
            "\\bplay\\(?:soundloop\\|sound\\|social\\|step\\|amb\\|music\\)\\s-*(\\s-*[^,]+,\\s-*\\([^)\n]+\\)"
            text pos)
      (let* ((raw (match-string 1 text))
             (expr (string-trim raw)))
        (setq expr (replace-regexp-in-string "[[:space:]]*[),].*$" "" expr))
        (push expr exprs))
      (setq pos (match-end 0)))
    (nreverse (delete-dups exprs))))

(defun elmud--soundpack-msdp-template (expr var)
  "Return a sound template string for EXPR using MSDP VAR."
  (let ((var-re (regexp-quote var)))
    (cond
     ((string-match
       (format "^\"\\([^\"]+\\)\"\\s-*\\.\\.\\s-*\\(?:tostring\\|tonumber\\)\\s-*(request\\.%s)\\s-*\\.\\.\\s-*\"\\([^\"]+\\)\"$"
               var-re)
       expr)
      (format "%s%%s%s" (match-string 1 expr) (match-string 2 expr)))
     ((string-match
       (format "^\"\\([^\"]+\\)\"\\s-*\\.\\.\\s-*request\\.%s\\s-*\\.\\.\\s-*\"\\([^\"]+\\)\"$"
               var-re)
       expr)
      (format "%s%%s%s" (match-string 1 expr) (match-string 2 expr)))
     (t nil))))

(defun elmud--soundpack-op-from-string (op)
  "Return comparison operator symbol for OP string."
  (pcase op
    ("==" 'eq)
    ("=" 'eq)
    ("~=" 'ne)
    (">" 'gt)
    (">=" 'ge)
    ("<" 'lt)
    ("<=" 'le)
    (_ 'any)))

(defun elmud--soundpack-msdp-block-triggers (var lines sounds-dir)
  "Parse MSDP trigger LINES for VAR using SOUNDS-DIR."
  (let ((op 'any)
        (value nil)
        (assign-var nil)
        (current-value nil)
        (triggers nil)
        (skipped 0))
    (dolist (line lines)
      (when (string-match
             (format "tonumber(request\\.%s)\\s-*\\([><=~]=?\\)\\s-*\\([0-9]+\\)"
                     (regexp-quote var))
             line)
        (setq op (elmud--soundpack-op-from-string (match-string 1 line)))
        (setq value (string-to-number (match-string 2 line))))
      (when (string-match "^\\s-*end\\b" line)
        (setq current-value nil))
      (when (string-match
             (format "^\\s-*\\([A-Za-z_]+\\)\\s-*=\\s-*tonumber(request\\.%s)"
                     (regexp-quote var))
             line)
        (setq assign-var (match-string 1 line)))
      (when (and assign-var
                 (string-match
                  (format "\\b%s\\s-*==\\s-*\\([0-9]+\\)" (regexp-quote assign-var))
                  line))
        (setq current-value (string-to-number (match-string 1 line))))
      (dolist (expr (elmud--soundpack-extract-lua-sound-exprs line))
        (let ((sounds (elmud--soundpack-resolve-sounds (list expr) sounds-dir)))
          (cond
           (sounds
            (push (elmud-msdp-trigger-create
                   :var var
                   :op (if current-value 'eq op)
                   :value (if current-value current-value value)
                   :sound sounds)
                  triggers))
           (t
            (let ((template (elmud--soundpack-msdp-template expr var)))
              (if template
                  (push (elmud-msdp-trigger-create
                         :var var
                         :op (if current-value 'eq op)
                         :value (if current-value current-value value)
                         :sound nil
                         :sound-template template)
                        triggers)
                (setq skipped (1+ skipped)))))))))
    (cons (nreverse triggers) skipped)))

(defun elmud--soundpack-extract-msdp-lines (xml-file)
  "Extract Lua lines from MSDP handler function in XML-FILE."
  (with-temp-buffer
    (insert-file-contents xml-file)
    (goto-char (point-min))
    (when (re-search-forward "function OnPluginTelnetSubnegotiation" nil t)
      (let ((start (match-end 0)))
        (when (re-search-forward
               "end -- function OnPluginTelnetSubnegotiation" nil t)
          (let ((block (buffer-substring-no-properties start (match-beginning 0))))
            (split-string block "\n" t)))))))

(defun elmud--soundpack-extract-msdp-report-vars (xml-file)
  "Extract MSDP report variable names from XML-FILE."
  (let (vars)
    (with-temp-buffer
      (insert-file-contents xml-file)
      (goto-char (point-min))
      (while (re-search-forward
              "REPORT'\\s-*\\.\\.\\s-*string\\.char(MSDP_VAL)\\s-*\\.\\.\\s-*'\\([A-Z0-9_]+\\)'"
              nil t)
        (push (match-string 1) vars)))
    (nreverse (delete-dups vars))))

(defun elmud--soundpack-parse-mushclient-msdp (xml-file sounds-dir)
  "Parse MSDP triggers from Mushclient XML-FILE using SOUNDS-DIR."
  (let* ((lines (elmud--soundpack-extract-msdp-lines xml-file))
         (current-var nil)
         (block-lines nil)
         (triggers nil)
         (skipped 0))
    (when lines
      (dolist (line lines)
        (if (string-match
             "^\\s-*\\(?:if\\|elseif\\)\\s-+nil\\s-*~=\\s-*request\\.\\([A-Z0-9_]+\\)\\s-+then"
             line)
            (progn
              (when current-var
                (pcase-let ((`(,block-triggers . ,block-skipped)
                             (elmud--soundpack-msdp-block-triggers
                              current-var (nreverse block-lines) sounds-dir)))
                  (setq triggers (append triggers block-triggers))
                  (setq skipped (+ skipped block-skipped))))
              (setq current-var (match-string 1 line))
              (setq block-lines nil))
          (push line block-lines)))
      (when current-var
        (pcase-let ((`(,block-triggers . ,block-skipped)
                     (elmud--soundpack-msdp-block-triggers
                      current-var (nreverse block-lines) sounds-dir)))
          (setq triggers (append triggers block-triggers))
          (setq skipped (+ skipped block-skipped)))))
    (cons triggers skipped)))

(defun elmud--trigger-equal-p (left right)
  "Return non-nil when LEFT and RIGHT triggers are equivalent."
  (and (equal (elmud-trigger-pattern left) (elmud-trigger-pattern right))
       (eq (elmud-trigger-action left) (elmud-trigger-action right))
       (equal (elmud-trigger-sound left) (elmud-trigger-sound right))
       (eq (elmud-trigger-speak-mode left) (elmud-trigger-speak-mode right))))

(defun elmud--soundpack-convert-pcre-to-emacs (pattern)
  "Convert PCRE regex PATTERN to Emacs regex syntax."
  (with-temp-buffer
    (let ((len (length pattern))
          (i 0)
          (inside-class nil))
      (while (< i len)
        (let ((char (aref pattern i)))
          (cond
           ;; Escape sequence
           ((eq char ?\\)
            (setq i (1+ i))
            (if (>= i len)
                (insert "\\\\")
              (let ((next (aref pattern i)))
                (cond
                 (inside-class
                  (cond
                   ((eq next ?d) (insert "0-9"))
                   ((eq next ?s) (insert "[:space:]"))
                   (t (insert (char-to-string next)))))
                 (t
                  ;; Outside []
                  (cond
                   ((eq next ?\() (insert "("))
                   ((eq next ?\)) (insert ")"))
                   ((eq next ?d) (insert "[0-9]"))
                   ((eq next ?s) (insert "[[:space:]]"))
                   ((eq next ?|) (insert "|"))
                   (t (insert "\\\\" (char-to-string next)))))))))

           ;; Character class start
           ((eq char ?\[)
            (setq inside-class t)
            (insert "["))

           ;; Character class end
           ((and inside-class (eq char ?\]))
            (setq inside-class nil)
            (insert "]"))

           ;; Grouping parens
           ((eq char ?\()
            (if inside-class
                (insert "(")
              (insert "\\\\(")))

           ((eq char ?\))
            (if inside-class
                (insert ")")
              (insert "\\\\)")))

           ;; Alternation
           ((eq char ?|)
            (if inside-class
                (insert "|")
              (insert "\\\\|")))

           ;; Default
           (t (insert char))))
          (setq i (1+ i))))
      (buffer-string)))

(defun elmud--soundpack-parse-mushclient-triggers (xml-file sounds-dir)
  "Parse Mushclient XML-FILE and return (TRIGGERS . SKIPPED)."
  (let (triggers
        (skipped 0))
    (with-temp-buffer
      (insert-file-contents xml-file)
      (goto-char (point-min))
      (while (re-search-forward "<trigger\\b" nil t)
        (let ((start (match-beginning 0)))
          (when (re-search-forward "</trigger>" nil t)
            (let* ((block (buffer-substring-no-properties start (match-end 0)))
                   (match (when (string-match "match=\"\\([^\"]+\\)\"" block)
                            (match-string 1 block)))
                   (regexp (when (string-match "regexp=\"\\([^\"]+\\)\"" block)
                             (match-string 1 block)))
                   (pattern (when match
                              (if (string= (or regexp "") "y")
                                  (elmud--soundpack-convert-pcre-to-emacs match)
                                (regexp-quote match))))
                   (exprs (elmud--soundpack-extract-sound-exprs block))
                   (sounds (elmud--soundpack-resolve-sounds exprs sounds-dir)))
              (if (and pattern sounds)
                  (push (elmud-trigger-create
                         :pattern pattern
                         :action 'sound
                         :sound sounds
                         :speak-mode 'line)
                        triggers)
                (when match
                  (setq skipped (1+ skipped)))))))))
    (cons (nreverse triggers) skipped)))

(defun elmud-import-mushclient-soundpack (&optional xml-file sounds-dir)
  "Import Mushclient XML triggers into the current buffer.
This also imports MSDP-based sound triggers when present."
  (interactive)
  (let* ((xml (or xml-file elmud-soundpack-mushclient-xml
                  (elmud--soundpack-read-xml)))
         (sounds (or sounds-dir elmud-soundpack-sounds-dir
                     (elmud--soundpack-read-sounds-dir))))
    (unless (and xml (file-exists-p xml))
      (user-error "Missing or invalid Mushclient XML path"))
    (unless (and sounds (file-directory-p sounds))
      (user-error "Missing or invalid soundpack sounds directory"))
    (setq elmud-soundpack-mushclient-xml xml)
    (setq elmud-soundpack-sounds-dir sounds)
    (pcase-let* ((`(,triggers . ,skipped)
                  (elmud--soundpack-parse-mushclient-triggers xml sounds))
                 (`(,msdp-triggers . ,msdp-skipped)
                  (elmud--soundpack-parse-mushclient-msdp xml sounds))
                 (report-vars (elmud--soundpack-extract-msdp-report-vars xml)))
      (let ((added 0)
            (dupes 0)
            (msdp-added 0)
            (msdp-dupes 0))
        (dolist (trigger triggers)
          (if (cl-some (lambda (existing)
                         (elmud--trigger-equal-p existing trigger))
                       elmud-triggers)
              (setq dupes (1+ dupes))
            (elmud--add-trigger trigger)
            (setq added (1+ added))))
        (dolist (trigger msdp-triggers)
          (if (cl-some (lambda (existing)
                         (elmud--msdp-trigger-equal-p existing trigger))
                       elmud-msdp-triggers)
              (setq msdp-dupes (1+ msdp-dupes))
            (push trigger elmud-msdp-triggers)
            (setq msdp-added (1+ msdp-added))))
        (when report-vars
          (setq elmud-msdp-report-variables report-vars))
        (elmud--persist-triggers)
        (elmud--persist-msdp-triggers)
        (when report-vars
          (elmud--persist-msdp-reports)
          (elmud--msdp-send-reports))
        (message "Imported %d line triggers (%d skipped, %d duplicates) and %d MSDP triggers (%d skipped, %d duplicates)."
                 added skipped dupes msdp-added msdp-skipped msdp-dupes)))))

(defun elmud--soundpack-ensure-directory (dir)
  "Ensure DIR exists."
  (unless (file-directory-p dir)
    (make-directory dir t)))

(defun elmud--soundpack-git (dir &rest args)
  "Run git ARGS in DIR, returning non-nil on success."
  (let ((git (executable-find "git")))
    (if (not git)
        (progn
          (message "Git not available for soundpack setup.")
          nil)
      (let* ((default-directory dir)
             (buffer (get-buffer-create "*ElMUD Soundpack*"))
             (exit (apply #'call-process git nil buffer t args)))
        (if (and (numberp exit) (zerop exit))
            t
          (message "Git soundpack command failed (see *ElMUD Soundpack*).")
          nil)))))

(defun elmud--soundpack-ensure-repo (name url)
  "Ensure soundpack NAME is cloned from URL under base directory."
  (elmud--soundpack-ensure-directory elmud-soundpack-base-directory)
  (let* ((target (expand-file-name name elmud-soundpack-base-directory))
         (git-dir (expand-file-name ".git" target)))
    (cond
     ((file-directory-p git-dir)
      (when elmud-soundpack-auto-update
        (elmud--soundpack-git target "pull" "--ff-only"))
      target)
     ((and url (elmud--soundpack-git elmud-soundpack-base-directory
                                     "clone" url name))
      (when (file-directory-p target) target))
     (t nil))))

(defun elmud--soundpack-find-worlds-dir (root)
  "Return a Mushclient worlds directory under ROOT."
  (let ((candidate (expand-file-name "MUSHclient/worlds" root)))
    (cond
     ((file-directory-p candidate) candidate)
     (t
      (cl-loop for dir in (directory-files-recursively root "^worlds$" t)
               when (file-directory-p (expand-file-name "plugins" dir))
               return dir)))))

(defun elmud--soundpack-find-plugin-xml (worlds-dir)
  "Return a plugin XML file under WORLDS-DIR."
  (let ((plugins (expand-file-name "plugins" worlds-dir)))
    (when (file-directory-p plugins)
      (let ((candidate (expand-file-name "MSDP_handler.xml" plugins)))
        (if (file-exists-p candidate)
            candidate
          (car (directory-files plugins t "\\.xml\\'")))))))

(defun elmud--soundpack-find-sounds-dir (worlds-dir)
  "Return a sounds directory under WORLDS-DIR."
  (let ((sounds (expand-file-name "sounds" worlds-dir)))
    (when (file-directory-p sounds) sounds)))

(defun elmud--soundpack-guess-alter-aeon-installer ()
  "Return a likely Alter Aeon installer path."
  (let* ((base (file-name-directory (or load-file-name buffer-file-name)))
         (candidate (and base
                         (expand-file-name "external/alter-aeon-mush-z.exe" base))))
    (when (and candidate (file-exists-p candidate))
      candidate)))

(defun elmud--soundpack-extract-repo-from-bat (bat-file)
  "Return a git clone URL found in BAT-FILE."
  (with-temp-buffer
    (insert-file-contents bat-file)
    (when (re-search-forward "git\\s-+clone\\s-+\\(https?://[^[:space:]]+\\)" nil t)
      (match-string 1))))

(defun elmud--soundpack-extract-alter-aeon-installer (installer dest)
  "Extract Alter Aeon INSTALLER into DEST."
  (let ((tool (executable-find "innoextract")))
    (if (not tool)
        (progn
          (message "innoextract not available; cannot extract Alter Aeon installer.")
          nil)
      (elmud--soundpack-ensure-directory dest)
      (let ((exit (call-process tool nil "*ElMUD Soundpack*" t
                                "-d" dest "-q" installer)))
        (and (numberp exit) (zerop exit))))))

(defun elmud--soundpack-discover-alter-aeon-repo ()
  "Discover Alter Aeon soundpack repo from the installer."
  (let* ((installer (or elmud-soundpack-alter-aeon-installer
                        (elmud--soundpack-guess-alter-aeon-installer)))
         (extract-dir (expand-file-name "alter-aeon-installer"
                                        elmud-soundpack-base-directory)))
    (elmud--soundpack-ensure-directory elmud-soundpack-base-directory)
    (when (and installer (file-exists-p installer))
      (when (elmud--soundpack-extract-alter-aeon-installer installer extract-dir)
        (let ((bat (car (directory-files-recursively extract-dir "\\.bat\\'" t))))
          (when bat
            (elmud--soundpack-extract-repo-from-bat bat)))))))

(defun elmud--soundpack-setup-erion ()
  "Ensure the Erion soundpack is available and imported."
  (let* ((root (elmud--soundpack-ensure-repo "erion" elmud-soundpack-erion-repo))
         (worlds (and root (expand-file-name "MUSHclient/worlds" root)))
         (xml (and worlds (expand-file-name "plugins/MSDP_handler.xml" worlds)))
         (sounds (and worlds (expand-file-name "sounds" worlds))))
    (when (and xml (file-exists-p xml) sounds (file-directory-p sounds))
      (setq-local elmud-soundpack-mushclient-xml xml)
      (setq-local elmud-soundpack-sounds-dir sounds)
      (unless (and elmud-triggers elmud-msdp-triggers)
        (elmud-import-mushclient-soundpack xml sounds)))))

(defun elmud--soundpack-setup-alter-aeon ()
  "Ensure the Alter Aeon soundpack is available and imported."
  (let* ((repo (or elmud-soundpack-alter-aeon-repo
                   (elmud--soundpack-discover-alter-aeon-repo)))
         (_ (when repo (setq elmud-soundpack-alter-aeon-repo repo)))
         (root (and repo (elmud--soundpack-ensure-repo "alter-aeon" repo)))
         (worlds (and root (elmud--soundpack-find-worlds-dir root)))
         (xml (and worlds (elmud--soundpack-find-plugin-xml worlds)))
         (sounds (and worlds (elmud--soundpack-find-sounds-dir worlds))))
    (when (and xml (file-exists-p xml) sounds (file-directory-p sounds))
      (setq-local elmud-soundpack-mushclient-xml xml)
      (setq-local elmud-soundpack-sounds-dir sounds)
      (unless (and elmud-triggers elmud-msdp-triggers)
        (elmud-import-mushclient-soundpack xml sounds)))))

(defun elmud--soundpack-auto-setup (mud)
  "Automatically set up soundpack assets for MUD."
  (when (and elmud-soundpack-auto-setup mud)
    (pcase (elmud-mud-soundpack mud)
      ('erion (elmud--soundpack-setup-erion))
      ('alter-aeon (elmud--soundpack-setup-alter-aeon))
      (_ nil))))

(defun elmud--add-trigger (trigger)
  "Add TRIGGER to the current buffer's trigger list.
Returns t if added, nil if trigger has invalid pattern."
  (let ((pattern (elmud-trigger-pattern trigger)))
    ;; Validate regex pattern before adding
    (condition-case err
        (progn
          (string-match pattern "")  ; Test if pattern is valid
          (if elmud-trigger-append
              (setq elmud-triggers (append elmud-triggers (list trigger)))
            (push trigger elmud-triggers))
          t)  ; Return success
      (invalid-regexp
       ;; Pattern is invalid, don't add the trigger
       nil))))

(defun elmud--sound-label (sound)
  "Return a display label for SOUND."
  (cond
   ((null sound) nil)
   ((listp sound) (format "random[%d]" (length sound)))
   (t (format "%s" sound))))

(defun elmud--trigger-display (trigger index)
  "Return a display string for TRIGGER at INDEX."
  (let* ((action (elmud-trigger-action trigger))
         (pattern (elmud-trigger-pattern trigger))
         (sound (elmud-trigger-sound trigger))
         (sound-label (elmud--sound-label sound))
         (speak-mode (elmud-trigger-speak-mode trigger))
         (speak-label (pcase speak-mode
                        ('rest "rest")
                        ('line "line")
                        (_ "none"))))
    (format "%d: %s %s%s"
            index
            (symbol-name action)
            pattern
            (if (and (eq action 'sound) sound-label)
                (format " -> %s [%s]" sound-label speak-label)
              ""))))

(defun elmud--trigger-choices ()
  "Return an alist of display strings to triggers."
  (let ((index 1)
        (choices nil))
    (dolist (trigger elmud-triggers)
      (push (cons (elmud--trigger-display trigger index) trigger) choices)
      (setq index (1+ index)))
    (nreverse choices)))

(defun elmud-add-trigger (start end &optional regexp)
  "Add a trigger from region START to END.
When REGEXP is non-nil, use the text as a regular expression.
When the region is inactive, prompt for trigger text."
  (interactive
   (list
    (when (use-region-p) (region-beginning))
    (when (use-region-p) (region-end))
    current-prefix-arg))
  (let* ((snippet (if (and start end)
                      (buffer-substring-no-properties start end)
                    (read-string "Trigger text: ")))
         (text (string-trim snippet)))
    (when (string-empty-p text)
      (user-error "No trigger text provided"))
    (when (string-match-p "\n" text)
      (setq text (car (split-string text "\n" t))))
    (let* ((action (intern
                    (completing-read "Trigger action: "
                                     '("gag" "sound")
                                     nil t)))
           (sound (when (eq action 'sound)
                    (elmud--read-sound)))
           (speak-mode (when (eq action 'sound)
                         (elmud--read-speak-mode)))
           (pattern (if regexp text (regexp-quote text)))
           (trigger (elmud-trigger-create
                     :pattern pattern
                     :action action
                     :sound sound
                     :speak-mode speak-mode)))
      (elmud--add-trigger trigger)
      (elmud--persist-triggers)
      (message "Added %s trigger for: %s"
               action text))))

(defun elmud-add-regexp-trigger (start end)
  "Add a regexp trigger from region START to END."
  (interactive
   (list
    (when (use-region-p) (region-beginning))
    (when (use-region-p) (region-end))))
  (elmud-add-trigger start end t))

(defun elmud-list-triggers ()
  "List active triggers for the current buffer."
  (interactive)
  (if (null elmud-triggers)
      (message "No triggers defined.")
    (with-output-to-temp-buffer "*ElMUD Triggers*"
      (princ "ElMUD Triggers:\n\n")
      (dolist (choice (elmud--trigger-choices))
        (princ (car choice))
        (princ "\n")))))

(defun elmud-delete-trigger ()
  "Delete a trigger from the current buffer."
  (interactive)
  (if (null elmud-triggers)
      (message "No triggers to delete.")
    (let* ((choices (elmud--trigger-choices))
           (selection (completing-read "Delete trigger: "
                                       choices nil t))
           (trigger (cdr (assoc selection choices))))
      (setq elmud-triggers (delq trigger elmud-triggers))
      (elmud--persist-triggers)
      (message "Deleted trigger: %s" selection))))

(defun elmud-edit-trigger ()
  "Edit a trigger in the current buffer."
  (interactive)
  (if (null elmud-triggers)
      (message "No triggers to edit.")
    (let* ((choices (elmud--trigger-choices))
           (selection (completing-read "Edit trigger: " choices nil t))
           (trigger (cdr (assoc selection choices)))
           (index (cl-position trigger elmud-triggers))
           (pattern (read-string "Pattern (regexp): "
                                 (elmud-trigger-pattern trigger)))
           (action (intern
                    (completing-read "Trigger action: "
                                     '("gag" "sound")
                                     nil t
                                     (symbol-name
                                      (elmud-trigger-action trigger)))))
           (sound (when (eq action 'sound)
                    (let ((current (elmud-trigger-sound trigger)))
                      (elmud--read-sound
                       (if (listp current) (car current) current)))))
           (speak-mode (when (eq action 'sound)
                         (elmud--read-speak-mode
                          (elmud-trigger-speak-mode trigger))))
           (updated (elmud-trigger-create
                     :pattern pattern
                     :action action
                     :sound sound
                     :speak-mode speak-mode)))
      (when (numberp index)
        (setf (nth index elmud-triggers) updated)
        (elmud--persist-triggers)
        (message "Updated trigger: %s" selection)))))

(defun elmud-connect (mud)
  "Connect to MUD using struct MUD definition."
  (let* ((name (elmud-mud-name mud))
         (host (elmud-mud-host mud))
         (port (elmud-mud-port mud))
         (tls (elmud-mud-tls mud))
         (buffer-name (format "*ElMUD: %s*" name))
         (buffer (get-buffer-create buffer-name))
         (process nil))
    (with-current-buffer buffer
      (elmud-mode)
      (setq elmud-mud-info mud)
      (setq elmud-gmcp-data (make-hash-table :test 'equal))
      (setq elmud-msdp-data (make-hash-table :test 'equal))
      (setq elmud-telnet-subneg-buffer (string-to-unibyte ""))
      (elmud--load-triggers)
      (elmud--load-msdp-triggers)
      (elmud--load-msdp-reports)
      (elmud--soundpack-auto-setup mud)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (let ((start (point)))
          (insert (format "Connecting to %s (%s:%d)...\n" name host port))
          (add-text-properties start (point) '(read-only t rear-nonsticky t))))
      (condition-case err
          (setq process
                (if tls
                  (open-network-stream
                     (format "elmud-%s" name)
                     buffer host port
                     :type 'tls
                     :coding 'binary)
                  (make-network-process
                   :name (format "elmud-%s" name)
                   :buffer buffer
                   :host host
                   :service port
                   :coding 'binary)))
        (error
         (let ((inhibit-read-only t))
           (insert (format "\nConnection failed: %s\n" (error-message-string err))))
         nil))
      (when process
        (set-process-coding-system process 'binary 'binary)
        (set-process-filter process #'elmud-process-filter)
        (set-process-sentinel process #'elmud-process-sentinel)
        (setq elmud-process process)
        (push (cons buffer process) elmud-connections)
        (goto-char (point-max))
        (let ((inhibit-read-only t)
              (start (point)))
          (insert "Connected!\n\n")
          (add-text-properties start (point) '(read-only t rear-nonsticky t)))
        (elmud--insert-prompt)))
    (switch-to-buffer buffer)
    buffer))

(defun elmud-disconnect (&optional buffer)
  "Disconnect MUD in BUFFER (defaults to current buffer)."
  (interactive)
  (let* ((buf (or buffer (current-buffer)))
         (proc (buffer-local-value 'elmud-process buf)))
    (when (and proc (process-live-p proc))
      (delete-process proc))
    (setq elmud-connections
          (assq-delete-all buf elmud-connections))))

(defun elmud-send (string)
  "Send STRING to the MUD process."
  (when (and elmud-process (process-live-p elmud-process))
    (process-send-string
     elmud-process
     (concat (elmud--encode-string string)
             (unibyte-string 13 10)))))

;;;  Telnet Protocol Engine

(defun elmud-telnet-send-command (cmd &rest args)
  "Send telnet command CMD with ARGS to the MUD."
  (when (and elmud-process (process-live-p elmud-process))
    (let ((bytes (apply #'unibyte-string elmud-telnet-IAC cmd args)))
      (process-send-string elmud-process bytes))))

(defun elmud-telnet-send-subneg (option &rest data)
  "Send telnet subnegotiation for OPTION with DATA."
  (when (and elmud-process (process-live-p elmud-process))
    (let ((bytes (concat
                  (unibyte-string elmud-telnet-IAC elmud-telnet-SB option)
                  (apply
                   #'concat
                   (mapcar
                    (lambda (item)
                      (cond
                       ((stringp item) (elmud--encode-string item))
                       ((integerp item) (unibyte-string item))
                       ((listp item) (apply #'unibyte-string item))
                       ((vectorp item) (apply #'unibyte-string (append item nil)))
                       (t (error "Unsupported telnet data: %S" item))))
                    data))
                  (unibyte-string elmud-telnet-IAC elmud-telnet-SE))))
      (process-send-string elmud-process bytes))))

(defun elmud--naws-bytes (width height)
  "Return NAWS byte sequence for WIDTH and HEIGHT."
  (list (logand (ash width -8) #xff)
        (logand width #xff)
        (logand (ash height -8) #xff)
        (logand height #xff)))

(defun elmud--window-dimensions ()
  "Return (WIDTH HEIGHT) for the current buffer window."
  (let ((window (get-buffer-window (current-buffer) t)))
    (if (window-live-p window)
        (list (window-body-width window)
              (window-body-height window))
      (list elmud-terminal-width elmud-terminal-height))))

(defun elmud-compute-mtts ()
  "Compute MTTS bitvector based on client capabilities."
  (let ((mtts (logior elmud-mtts-ANSI
                      elmud-mtts-VT100
                      elmud-mtts-UTF8
                      elmud-mtts-256-COLORS)))
    (when elmud-announce-screen-reader
      (setq mtts (logior mtts elmud-mtts-SCREEN-READER)))
    mtts))

(defun elmud-handle-ttype-request ()
  "Handle TTYPE SEND request from server."
  (setq elmud-ttype-count (1+ elmud-ttype-count))
  (let ((response
         (pcase elmud-ttype-count
           (1 elmud-client-name)
           (2 "XTERM-256COLOR")
           (_ (format "MTTS %d" (elmud-compute-mtts))))))
    (elmud-telnet-send-subneg
     elmud-telnet-OPT-TTYPE
     elmud-telnet-TTYPE-IS
     response)))

(defun elmud-handle-gmcp-data (data)
  "Handle GMCP DATA received from server."
  (let* ((decoded (elmud--decode-string data))
         (space-pos (cl-position ?\s decoded))
         (package (if space-pos
                      (substring decoded 0 space-pos)
                    decoded))
         (json-str (if space-pos
                       (substring decoded (1+ space-pos))
                     ""))
         (parsed nil))
    (when (and json-str (not (string-empty-p json-str)))
      (condition-case nil
          (setq parsed (json-read-from-string json-str))
        (error nil)))
    (puthash package parsed elmud-gmcp-data)
    (run-hook-with-args 'elmud-gmcp-hook package parsed)))

(defun elmud--msdp-report-bytes (variable)
  "Return MSDP bytes for reporting VARIABLE."
  (append (list elmud-msdp-VAR)
          (string-to-list "REPORT")
          (list elmud-msdp-VAL)
          (string-to-list variable)))

(defun elmud--msdp-send-report (variable)
  "Request MSDP VARIABLE updates from the server."
  (elmud-telnet-send-subneg elmud-telnet-OPT-MSDP
                            (elmud--msdp-report-bytes variable)))

(defun elmud--msdp-send-reports ()
  "Request MSDP variables listed in `elmud-msdp-report-variables'."
  (when (and elmud-msdp-enabled elmud-msdp-report-variables)
    (dolist (variable elmud-msdp-report-variables)
      (elmud--msdp-send-report variable))))

(defun elmud-handle-subnegotiation (option data)
  "Handle completed subnegotiation for OPTION with DATA."
  (pcase option
    ((pred (= elmud-telnet-OPT-TTYPE))
     (when (and (> (length data) 0)
                (= (aref data 0) elmud-telnet-TTYPE-SEND))
       (elmud-handle-ttype-request)))
    ((pred (= elmud-telnet-OPT-MSDP))
     (elmud-handle-msdp-data data))
    ((pred (= elmud-telnet-OPT-GMCP))
     (elmud-handle-gmcp-data data))))

(defun elmud-handle-will (option)
  "Handle WILL OPTION from server."
  (pcase option
    ((pred (= elmud-telnet-OPT-ECHO))
     ;; Server will echo - don't echo locally
     (elmud-telnet-send-command elmud-telnet-DO option))
    ((pred (= elmud-telnet-OPT-SGA))
     ;; Suppress go-ahead
     (elmud-telnet-send-command elmud-telnet-DO option))
    ((pred (= elmud-telnet-OPT-GMCP))
     ;; Enable GMCP
     (setq elmud-gmcp-enabled t)
     (elmud-telnet-send-command elmud-telnet-DO option)
     ;; Send GMCP hello
     (elmud-telnet-send-subneg
      elmud-telnet-OPT-GMCP
      (format "Core.Hello %s"
              (json-encode
               `(("client" . ,elmud-client-name)
                 ("version" . ,elmud-client-version))))))
    ((pred (= elmud-telnet-OPT-MSDP))
     (setq elmud-msdp-enabled t)
     (elmud-telnet-send-command elmud-telnet-DO option)
     (elmud--msdp-send-reports))
    (_
     ;; Unknown option - refuse
     (elmud-telnet-send-command elmud-telnet-DONT option))))

(defun elmud-handle-do (option)
  "Handle DO OPTION from server."
  (pcase option
    ((pred (= elmud-telnet-OPT-TTYPE))
     ;; Will send terminal type
     (elmud-telnet-send-command elmud-telnet-WILL option))
    ((pred (= elmud-telnet-OPT-NAWS))
     ;; Will send window size
     (elmud-telnet-send-command elmud-telnet-WILL option)
     ;; Send a reasonable window size
     (pcase-let ((`(,width ,height) (elmud--window-dimensions)))
       (apply #'elmud-telnet-send-subneg
              elmud-telnet-OPT-NAWS
              (elmud--naws-bytes width height))))
    ((pred (= elmud-telnet-OPT-MSDP))
     ;; Will send MSDP data
     (setq elmud-msdp-enabled t)
     (elmud-telnet-send-command elmud-telnet-WILL option)
     (elmud--msdp-send-reports))
    ((pred (= elmud-telnet-OPT-NEW-ENVIRON))
     ;; Will send environment
     (elmud-telnet-send-command elmud-telnet-WILL option))
    ((pred (= elmud-telnet-OPT-CHARSET))
     ;; Will negotiate charset
     (elmud-telnet-send-command elmud-telnet-WILL option))
    (_
     ;; Unknown option - refuse
     (elmud-telnet-send-command elmud-telnet-WONT option))))

(defun elmud-parse-telnet (string)
  "Parse telnet commands from STRING, return displayable text."
  (let* ((raw (if (multibyte-string-p string)
                  (encode-coding-string string 'binary)
                string))
         (i 0)
         (len (length raw))
         (output (string-to-unibyte ""))
        byte)
    (while (< i len)
      (setq byte (aref raw i))
      (pcase elmud-telnet-state
        ('normal
         (if (= byte elmud-telnet-IAC)
             (setq elmud-telnet-state 'iac)
           (setq output (concat output (unibyte-string byte)))))
        ('iac
         (pcase byte
           ((pred (= elmud-telnet-IAC))
            ;; Escaped IAC - literal 255
            (setq output (concat output (unibyte-string byte)))
            (setq elmud-telnet-state 'normal))
           ((pred (= elmud-telnet-WILL))
            (setq elmud-telnet-command 'will)
            (setq elmud-telnet-state 'command))
           ((pred (= elmud-telnet-WONT))
            (setq elmud-telnet-command 'wont)
            (setq elmud-telnet-state 'command))
           ((pred (= elmud-telnet-DO))
            (setq elmud-telnet-command 'do)
            (setq elmud-telnet-state 'command))
           ((pred (= elmud-telnet-DONT))
            (setq elmud-telnet-command 'dont)
            (setq elmud-telnet-state 'command))
           ((pred (= elmud-telnet-SB))
            (setq elmud-telnet-command 'sb)
            (setq elmud-telnet-state 'command))
           ((pred (= elmud-telnet-SE))
            (setq elmud-telnet-state 'normal))
           ((pred (= elmud-telnet-GA))
            (setq elmud-telnet-state 'normal))
           ((pred (= elmud-telnet-NOP))
            (setq elmud-telnet-state 'normal))
           (_
            (setq elmud-telnet-state 'normal))))
        ('command
         (pcase elmud-telnet-command
           ('will (elmud-handle-will byte))
           ('wont nil)  ; Acknowledge silently
           ('do (elmud-handle-do byte))
           ('dont nil)  ; Acknowledge silently
           ('sb
            (setq elmud-telnet-subneg-buffer (string-to-unibyte ""))
            (setq elmud-telnet-command byte)
            (setq elmud-telnet-state 'subneg)
            (setq i (1- i))))  ; Re-process this byte in subneg state
         (unless (eq elmud-telnet-command 'sb)
           (setq elmud-telnet-state 'normal)))
        ('subneg
         (if (= byte elmud-telnet-IAC)
             (setq elmud-telnet-state 'subneg-iac)
           (setq elmud-telnet-subneg-buffer
                 (concat elmud-telnet-subneg-buffer (unibyte-string byte)))))
        ('subneg-iac
         (pcase byte
           ((pred (= elmud-telnet-IAC))
            ;; Escaped IAC in subneg
            (setq elmud-telnet-subneg-buffer
                  (concat elmud-telnet-subneg-buffer (unibyte-string byte)))
            (setq elmud-telnet-state 'subneg))
           ((pred (= elmud-telnet-SE))
            ;; End of subnegotiation
            (elmud-handle-subnegotiation
             elmud-telnet-command
             elmud-telnet-subneg-buffer)
            (setq elmud-telnet-state 'normal))
           (_
            (setq elmud-telnet-state 'subneg)))))
      (setq i (1+ i)))
    output))

;;;  Output Processing

(defun elmud-filter-ascii-art (string)
  "Filter ASCII art patterns from STRING."
  (if (not elmud-filter-ascii-art)
      string
    (let ((lines (split-string string "\n" t))
          (result nil))
      (dolist (line lines)
        (unless (cl-some (lambda (pat)
                           (string-match-p pat line))
                         elmud-ascii-art-patterns)
          (push line result)))
      (if result
          (mapconcat #'identity (nreverse result) "\n")
        ""))))

(defun elmud-process-filter (process output)
  "Process filter for MUD output.
Handles telnet protocol, ANSI colors, and ASCII art filtering."
  (when (buffer-live-p (process-buffer process))
    (with-current-buffer (process-buffer process)
      (let* ((inhibit-read-only t)
             ;; Parse telnet commands first
             (text (elmud-parse-telnet output))
             (decoded (elmud--decode-string text))
             (normalized (elmud--normalize-output decoded))
             (had-trailing-newline (string-suffix-p "\n" normalized))
             ;; Filter ASCII art
             (filtered (elmud-filter-ascii-art normalized))
             (password-prompt (elmud--password-prompt-detected-p filtered))
             (trigger-result (elmud--apply-triggers filtered))
             (filtered (elmud--maybe-ensure-trailing-newline
                        (car trigger-result)
                        had-trailing-newline))
             (triggers-fired (cdr trigger-result))
             (moving (= (point) (process-mark process))))
        (when password-prompt
          (setq elmud--password-pending t)
          (elmud--schedule-password-prompt))
        (when triggers-fired
          (elmud--fire-triggers triggers-fired))
        (when (and filtered (not (string-empty-p filtered)))
          ;; Insert output at process mark
          (let ((output-text nil))
            (save-excursion
              (goto-char (process-mark process))
              ;; Apply ANSI colors
              (let ((start (point)))
                (insert filtered)
                (ansi-color-apply-on-region start (point))
                (add-text-properties start (point)
                                     '(read-only t rear-nonsticky t))
                (setq output-text (buffer-substring start (point))))
              (set-marker (process-mark process) (point)))
            ;; Auto-scroll if at end
            (when moving
              (goto-char (process-mark process)))
            ;; Run output hook for speech
            (run-hook-with-args 'elmud-output-hook output-text)))))))

(defun elmud-process-sentinel (process event)
  "Sentinel for MUD process state changes."
  (let ((buffer (process-buffer process)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (let ((inhibit-read-only t))
          (goto-char (point-max))
          (insert (format "\n[Connection %s]\n"
                          (string-trim event))))
        (run-hook-with-args 'elmud-disconnect-hook event)))))

;;;  Input Handling

(defun elmud-send-input ()
  "Send current line input to MUD."
  (interactive)
  (elmud--ensure-input-marker)
  (goto-char (point-max))
  (unless (and elmud-process (process-live-p elmud-process))
    (let ((inhibit-read-only t)
          (start (point)))
      (insert "You're not on a MUD right meow!\n")
      (add-text-properties start (1- (point)) '(face italic))
      (add-text-properties start (point) '(read-only t rear-nonsticky t)))
    (elmud--insert-prompt)
    (cl-return-from elmud-send-input))
  (when elmud--password-pending
    (elmud-read-password (current-buffer))
    (cl-return-from elmud-send-input))
  (let* ((end (point))
         (start (or elmud-input-start
                    (process-mark elmud-process)
                    (line-beginning-position)))
         (input (buffer-substring-no-properties start end)))
    (when (and input (not (string-empty-p (string-trim input))))
      ;; Store in history
      (ring-insert elmud-input-ring input)
      (setq elmud-input-ring-index 0)
      ;; Add face to input
      (let ((inhibit-read-only t))
        (add-text-properties start end '(face elmud-input-face)))
      ;; Send to process
      (elmud-send input))
    (let ((inhibit-read-only t))
      (add-text-properties start end '(read-only t rear-nonsticky t)))
    ;; Move to end and insert newline
    (let ((inhibit-read-only t))
      (goto-char (point-max))
      (insert "\n")
      (elmud--insert-prompt))))

(defun elmud-previous-input ()
  "Recall previous input from history."
  (interactive)
  (elmud--ensure-input-marker)
  (when (and elmud-input-ring
             (> (ring-length elmud-input-ring) 0))
    (let* ((start (or elmud-input-start
                      (process-mark elmud-process)
                      (line-beginning-position)))
           (input (ring-ref elmud-input-ring elmud-input-ring-index)))
      (let ((inhibit-read-only t))
        (delete-region start (point-max))
        (goto-char start)
        (insert input))
      (setq elmud-input-ring-index
            (mod (1+ elmud-input-ring-index)
                 (ring-length elmud-input-ring))))))

(defun elmud-next-input ()
  "Recall next input from history."
  (interactive)
  (elmud--ensure-input-marker)
  (when (and elmud-input-ring
             (> (ring-length elmud-input-ring) 0))
    (setq elmud-input-ring-index
          (mod (1- elmud-input-ring-index)
               (ring-length elmud-input-ring)))
    (let* ((start (or elmud-input-start
                      (process-mark elmud-process)
                      (line-beginning-position)))
           (input (ring-ref elmud-input-ring elmud-input-ring-index)))
      (let ((inhibit-read-only t))
        (delete-region start (point-max))
        (goto-char start)
        (insert input)))))

(defun elmud-clear-output ()
  "Clear output buffer, keeping connection."
  (interactive)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (when elmud-process
      (elmud--insert-prompt))))

;;;  Mode Definition

(defvar elmud-mode-map
  (let ((map (make-sparse-keymap)))
    (when (boundp 'global-map)
      (set-keymap-parent map global-map))
    (define-key map [remap describe-mode] #'elmud-describe-mode)
    (define-key map (kbd "RET") #'elmud-send-input)
    (define-key map (kbd "M-p") #'elmud-previous-input)
    (define-key map (kbd "M-n") #'elmud-next-input)
    (define-key map (kbd "C-c C-t") #'elmud-add-trigger)
    (define-key map (kbd "C-c C-r") #'elmud-add-regexp-trigger)
    (define-key map (kbd "C-c C-k") #'elmud-delete-trigger)
    (define-key map (kbd "C-c C-v") #'elmud-list-triggers)
    (define-key map (kbd "C-c C-e") #'elmud-edit-trigger)
    (define-key map (kbd "C-c C-p") #'elmud-read-password)
    (define-key map (kbd "C-c C-d") #'elmud-disconnect)
    (define-key map (kbd "C-c C-l") #'elmud-clear-output)
    (define-key map (kbd "C-c C-c") #'elmud-disconnect)
    map)
  "Keymap for `elmud-mode'.")

(defun elmud-describe-mode ()
  "Display a focused help buffer for ElMUD."
  (interactive)
  (with-help-window (help-buffer)
    (princ "ElMUD Mode\n\n")
    (princ "ElMUD is an accessible MUD client with Emacspeak integration.\n\n")
    (princ "Core Commands:\n")
    (princ "  RET          Send input\n")
    (princ "  M-p          Previous input\n")
    (princ "  M-n          Next input\n")
    (princ "  C-c C-l      Clear output\n")
    (princ "  C-c C-d      Disconnect\n")
    (princ "  C-c C-c      Disconnect\n\n")
    (princ "Triggers:\n")
    (princ "  C-c C-t      Add trigger (literal; use C-u for regexp)\n")
    (princ "  C-c C-r      Add regexp trigger\n")
    (princ "  C-c C-e      Edit trigger\n")
    (princ "  C-c C-k      Delete trigger\n")
    (princ "  C-c C-v      List triggers\n\n")
    (princ "Soundpacks:\n")
    (princ "  M-x elmud-import-mushclient-soundpack\n")
    (princ "  Customize `elmud-soundpack-auto-setup` for auto-setup\n\n")
    (princ "Security:\n")
    (princ "  C-c C-p      Prompt for password (no echo)\n")))

(define-derived-mode elmud-mode fundamental-mode "ElMUD"
  "Major mode for MUD client connections.

ElMUD provides an accessible MUD client with Emacspeak integration.
Text from the MUD is displayed with ANSI color support.
ASCII art patterns are filtered for better screen reader experience.

Commands:
\\{elmud-mode-map}"
  :group 'elmud
  ;; Buffer setup
  (setq buffer-undo-list t)  ; Disable undo for performance
  (setq buffer-read-only nil)
  ;; Input history
  (setq elmud-input-ring (make-ring elmud-input-ring-size))
  (setq elmud-input-ring-index 0)
  ;; Triggers
  (setq elmud-triggers nil)
  (setq elmud-msdp-triggers nil)
  (setq elmud-msdp-report-variables nil)
  (setq elmud-msdp-enabled nil)
  ;; Scroll settings
  (setq scroll-conservatively 101)
  ;; Telnet state
  (setq elmud-telnet-state 'normal)
  (setq elmud-ttype-count 0)
  ;; Kill buffer hook to close connection
  (add-hook 'kill-buffer-hook #'elmud--kill-buffer-hook nil t))

(defun elmud--kill-buffer-hook ()
  "Clean up when ElMUD buffer is killed."
  (when (and elmud-process (process-live-p elmud-process))
    (delete-process elmud-process))
  (setq elmud-connections
        (assq-delete-all (current-buffer) elmud-connections)))

;;;  User Interface

;;;###autoload
(defun elmud ()
  "Start ElMUD client.
Prompts user to select from predefined accessible MUDs
or create a new connection."
  (interactive)
  (let* ((mud-names (mapcar #'elmud-mud-name elmud-mud-list))
         (choices (append mud-names '("-- New Connection --")))
         (selection (completing-read "Select MUD: " choices nil t)))
    (cond
     ((string= selection "-- New Connection --")
      (call-interactively #'elmud-connect-custom))
     (t
      (let ((mud (cl-find selection elmud-mud-list
                          :key #'elmud-mud-name
                          :test #'string=)))
        (when mud
          (elmud-connect mud)))))))

;;;###autoload
(defun elmud-connect-custom (name host port &optional tls)
  "Connect to custom MUD with NAME at HOST:PORT.
Optional TLS enables encrypted connection."
  (interactive
   (list
    (read-string "MUD Name: ")
    (read-string "Host: ")
    (read-number "Port: " 23)
    (y-or-n-p "Use TLS? ")))
  (let ((mud (elmud-mud-create
              :name name
              :host host
              :port port
              :tls tls
              :description "Custom connection"
              :notes nil)))
    (elmud-connect mud)))

;;;###autoload
(defun elmud-setup-soundpack ()
  "Interactively set up soundpack for the current MUD connection.
This command helps configure the Mushclient XML file and sounds directory,
then imports all triggers and MSDP handlers."
  (interactive)
  (unless elmud-mud-info
    (user-error "Not in an ElMUD buffer"))
  (let* ((default-xml (elmud--soundpack-default-xml))
         (default-sounds (elmud--soundpack-default-sounds-dir))
         (auto-detected (and default-xml default-sounds
                            (file-exists-p default-xml)
                            (file-directory-p default-sounds))))
    (if (and auto-detected
             (y-or-n-p (format "Auto-detected soundpack at %s. Use it? "
                              (file-name-directory default-xml))))
        (progn
          (message "Using auto-detected soundpack...")
          (elmud-import-mushclient-soundpack default-xml default-sounds))
      (message "Please select soundpack XML and sounds directory manually...")
      (call-interactively #'elmud-import-mushclient-soundpack))))

;;;  Soundpack Update Management

(defun elmud--soundpack-git-output (dir &rest args)
  "Run git ARGS in DIR and return output as string, or nil on failure."
  (let ((git (executable-find "git")))
    (when git
      (let ((default-directory dir))
        (with-temp-buffer
          (let ((exit (apply #'call-process git nil t nil args)))
            (when (and (numberp exit) (zerop exit))
              (string-trim (buffer-string)))))))))

(defun elmud--soundpack-repo-info (name)
  "Return info plist for soundpack NAME, or nil if not a git repo."
  (let* ((target (expand-file-name name elmud-soundpack-base-directory))
         (git-dir (expand-file-name ".git" target)))
    (when (file-directory-p git-dir)
      (let* ((branch (elmud--soundpack-git-output target "rev-parse" "--abbrev-ref" "HEAD"))
             (local-hash (elmud--soundpack-git-output target "rev-parse" "HEAD"))
             (short-hash (and local-hash (substring local-hash 0 7)))
             (remote (elmud--soundpack-git-output target "config" "--get"
                                                  (format "branch.%s.remote" (or branch "main"))))
             (remote-url (and remote
                             (elmud--soundpack-git-output target "config" "--get"
                                                         (format "remote.%s.url" remote)))))
        (list :name name
              :path target
              :branch branch
              :hash short-hash
              :remote-url remote-url)))))

(defun elmud--soundpack-check-updates (name)
  "Check if updates are available for soundpack NAME.
Returns (STATUS . MESSAGE) where STATUS is one of:
  'up-to-date, 'updates-available, 'error, 'not-git"
  (let* ((target (expand-file-name name elmud-soundpack-base-directory))
         (git-dir (expand-file-name ".git" target)))
    (cond
     ((not (file-directory-p git-dir))
      (cons 'not-git (format "%s is not a git repository" name)))
     ((not (executable-find "git"))
      (cons 'error "Git executable not found"))
     (t
      (let ((default-directory target))
        ;; Fetch updates from remote
        (message "Fetching updates for %s..." name)
        (if (not (elmud--soundpack-git target "fetch"))
            (cons 'error "Failed to fetch from remote")
          (let* ((branch (elmud--soundpack-git-output target "rev-parse" "--abbrev-ref" "HEAD"))
                 (local (elmud--soundpack-git-output target "rev-parse" "HEAD"))
                 (remote (elmud--soundpack-git-output target "rev-parse"
                                                     (format "@{u}")))
                 (behind (when (and local remote (not (string= local remote)))
                          (elmud--soundpack-git-output target "rev-list" "--count"
                                                      (format "%s..%s" local remote)))))
            (cond
             ((not remote)
              (cons 'error "No upstream branch configured"))
             ((not behind)
              (cons 'up-to-date "Already up to date"))
             ((string= behind "0")
              (cons 'up-to-date "Already up to date"))
             (t
              (cons 'updates-available
                    (format "%s commit%s behind" behind
                           (if (string= behind "1") "" "s"))))))))))))

(defun elmud--soundpack-update-repo (name)
  "Update soundpack NAME from git remote.
Returns (SUCCESS . MESSAGE)."
  (let* ((target (expand-file-name name elmud-soundpack-base-directory))
         (git-dir (expand-file-name ".git" target)))
    (cond
     ((not (file-directory-p git-dir))
      (cons nil (format "%s is not a git repository" name)))
     ((not (executable-find "git"))
      (cons nil "Git executable not found"))
     (t
      (message "Updating %s..." name)
      (if (elmud--soundpack-git target "pull" "--ff-only")
          (cons t (format "Successfully updated %s" name))
        (cons nil (format "Failed to update %s (see *ElMUD Soundpack* buffer)" name)))))))

(defun elmud--soundpack-list-installed ()
  "Return list of installed soundpack names."
  (when (file-directory-p elmud-soundpack-base-directory)
    (cl-loop for entry in (directory-files elmud-soundpack-base-directory nil "^[^.]")
             for full-path = (expand-file-name entry elmud-soundpack-base-directory)
             when (file-directory-p full-path)
             collect entry)))

;;;###autoload
(defun elmud-soundpack-check-updates (&optional soundpack-name)
  "Check for updates to SOUNDPACK-NAME.
If SOUNDPACK-NAME is nil, check all installed soundpacks.
With prefix argument, prompt for which soundpack to check."
  (interactive
   (list
    (when current-prefix-arg
      (let ((installed (elmud--soundpack-list-installed)))
        (if installed
            (completing-read "Check soundpack: " installed nil t)
          (user-error "No soundpacks installed"))))))
  (if soundpack-name
      ;; Check single soundpack
      (pcase-let ((`(,status . ,message) (elmud--soundpack-check-updates soundpack-name)))
        (message "%s: %s" soundpack-name message)
        (when (eq status 'updates-available)
          (when (y-or-n-p (format "%s - %s. Update now? " soundpack-name message))
            (elmud-soundpack-update soundpack-name))))
    ;; Check all soundpacks
    (let* ((installed (elmud--soundpack-list-installed))
           (results nil))
      (if (not installed)
          (message "No soundpacks installed in %s" elmud-soundpack-base-directory)
        (dolist (name installed)
          (pcase-let ((`(,status . ,message) (elmud--soundpack-check-updates name)))
            (push (list name status message) results)))
        (let ((updates-available (cl-remove-if-not
                                 (lambda (r) (eq (nth 1 r) 'updates-available))
                                 results))
              (up-to-date (cl-remove-if-not
                          (lambda (r) (eq (nth 1 r) 'up-to-date))
                          results))
              (errors (cl-remove-if-not
                      (lambda (r) (memq (nth 1 r) '(error not-git)))
                      results)))
          (with-current-buffer (get-buffer-create "*ElMUD Soundpack Updates*")
            (let ((inhibit-read-only t))
              (erase-buffer)
              (insert "ElMUD Soundpack Update Check\n")
              (insert "============================\n\n")
              (when updates-available
                (insert (format "Updates Available (%d):\n" (length updates-available)))
                (dolist (entry updates-available)
                  (insert (format "  • %s - %s\n" (nth 0 entry) (nth 2 entry))))
                (insert "\n"))
              (when up-to-date
                (insert (format "Up to Date (%d):\n" (length up-to-date)))
                (dolist (entry up-to-date)
                  (insert (format "  ✓ %s\n" (nth 0 entry))))
                (insert "\n"))
              (when errors
                (insert (format "Errors (%d):\n" (length errors)))
                (dolist (entry errors)
                  (insert (format "  ✗ %s - %s\n" (nth 0 entry) (nth 2 entry))))
                (insert "\n"))
              (insert "\nCommands:\n")
              (insert "  M-x elmud-soundpack-update RET <name> - Update a soundpack\n")
              (insert "  M-x elmud-soundpack-update-all - Update all soundpacks\n")
              (goto-char (point-min))
              (view-mode))
            (display-buffer (current-buffer)))
          (if updates-available
              (message "%d soundpack%s with updates available (see *ElMUD Soundpack Updates*)"
                      (length updates-available)
                      (if (= (length updates-available) 1) "" "s"))
            (message "All soundpacks up to date")))))))

;;;###autoload
(defun elmud-soundpack-update (soundpack-name)
  "Update SOUNDPACK-NAME from its git remote."
  (interactive
   (list
    (let ((installed (elmud--soundpack-list-installed)))
      (if installed
          (completing-read "Update soundpack: " installed nil t)
        (user-error "No soundpacks installed")))))
  (pcase-let ((`(,success . ,message) (elmud--soundpack-update-repo soundpack-name)))
    (if success
        (progn
          (message "%s" message)
          (when (y-or-n-p "Soundpack updated. Re-import triggers now? ")
            (when (and elmud-mud-info
                      (elmud-mud-soundpack elmud-mud-info)
                      (eq (elmud-mud-soundpack elmud-mud-info)
                          (intern soundpack-name)))
              ;; Clear existing triggers and re-import
              (setq elmud-triggers nil)
              (setq elmud-msdp-triggers nil)
              (elmud--soundpack-auto-setup elmud-mud-info)
              (message "Triggers re-imported from updated soundpack"))))
      (user-error "%s" message))))

;;;###autoload
(defun elmud-soundpack-update-all ()
  "Update all installed soundpacks from their git remotes."
  (interactive)
  (let* ((installed (elmud--soundpack-list-installed))
         (updated 0)
         (failed 0))
    (if (not installed)
        (message "No soundpacks installed in %s" elmud-soundpack-base-directory)
      (dolist (name installed)
        (pcase-let ((`(,success . ,message) (elmud--soundpack-update-repo name)))
          (if success
              (setq updated (1+ updated))
            (setq failed (1+ failed)))
          (message "%s" message)))
      (message "Soundpack updates complete: %d updated, %d failed" updated failed)
      (when (and (> updated 0)
                elmud-mud-info
                (elmud-mud-soundpack elmud-mud-info))
        (when (y-or-n-p "Soundpacks updated. Re-import triggers for current MUD? ")
          (setq elmud-triggers nil)
          (setq elmud-msdp-triggers nil)
          (elmud--soundpack-auto-setup elmud-mud-info)
          (message "Triggers re-imported from updated soundpack"))))))

;;;###autoload
(defun elmud-soundpack-list ()
  "List all installed soundpacks and their status."
  (interactive)
  (let ((installed (elmud--soundpack-list-installed)))
    (if (not installed)
        (message "No soundpacks installed in %s" elmud-soundpack-base-directory)
      (with-current-buffer (get-buffer-create "*ElMUD Soundpacks*")
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert "ElMUD Installed Soundpacks\n")
          (insert "==========================\n\n")
          (insert (format "Base Directory: %s\n\n" elmud-soundpack-base-directory))
          (dolist (name installed)
            (let ((info (elmud--soundpack-repo-info name)))
              (insert (format "• %s\n" name))
              (if info
                  (progn
                    (insert (format "  Path: %s\n" (plist-get info :path)))
                    (insert (format "  Branch: %s\n" (or (plist-get info :branch) "unknown")))
                    (insert (format "  Commit: %s\n" (or (plist-get info :hash) "unknown")))
                    (when (plist-get info :remote-url)
                      (insert (format "  Remote: %s\n" (plist-get info :remote-url)))))
                (insert (format "  Path: %s\n"
                              (expand-file-name name elmud-soundpack-base-directory))
                        "  (Not a git repository)\n"))
              (insert "\n")))
          (insert "\nCommands:\n")
          (insert "  M-x elmud-soundpack-check-updates - Check for updates\n")
          (insert "  M-x elmud-soundpack-update - Update a soundpack\n")
          (insert "  M-x elmud-soundpack-update-all - Update all soundpacks\n")
          (goto-char (point-min))
          (view-mode))
        (display-buffer (current-buffer))))))

(provide 'elmud)
;;; elmud.el ends here
