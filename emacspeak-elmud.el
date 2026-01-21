;;; emacspeak-elmud.el --- Speech-enable ElMUD  -*- lexical-binding: t; -*-
;; $Author: tv.raman.tv $
;; Description:  Speech-enable ElMUD MUD client
;; Keywords: Emacspeak,  Audio Desktop, mud
;;;   LCD Archive entry:
;; emacspeak| T. V. Raman |tv.raman.tv@gmail.com
;; A speech interface to Emacs |
;;
;;  $Revision: 0 $ |
;; Location https://github.com/tvraman/emacspeak
;;
;;;   Copyright:
;; Copyright (C) 2025, T. V. Raman
;; All Rights Reserved.
;;
;; This file is not part of GNU Emacs, but the same permissions apply.
;;
;; GNU Emacs is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 2, or (at your option)
;; any later version.
;;
;; GNU Emacs is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs; see the file COPYING.  If not, write to
;; the Free Software Foundation, 51 Franklin Street, Fifth Floor,
;; Boston, MA 02110-1301, USA.

;; ;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;;; Commentary:
;; Speech-enable ElMUD, an accessible MUD client.

;;; Code:

(eval-when-compile (require 'cl-lib))
(cl-declaim  (optimize  (safety 0) (speed 3)))
(require 'ansi-color)
(require 'emacspeak-preamble)
(require 'subr-x)

(declare-function elmud-trigger-action "elmud" (trigger))
(declare-function elmud-trigger-sound "elmud" (trigger))
(declare-function elmud-msdp-trigger-sound "elmud" (trigger))
(declare-function elmud--soundpack-maybe-upload-sample "elmud" (symbol file))
(declare-function elmud--soundpack-validate-sound "elmud" (file &optional context))
(declare-function elmud--soundpack-pulse-too-large-p "elmud" (symbol))
(declare-function elmud--soundpack-sync "elmud" ())

(defgroup emacspeak-elmud nil
  "Emacspeak support for ElMUD."
  :group 'emacspeak
  :prefix "emacspeak-elmud-")

(defcustom emacspeak-elmud-speak-output 'queue
  "Control how MUD output is spoken."
  :type '(choice
          (const :tag "Queue output without interrupting" queue)
          (const :tag "Interrupt with new output" speak)
          (const :tag "Do not speak output automatically" nil))
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-ansi-face-voice-alist
  '((ansi-color-black voice-monotone-extra)
    (ansi-color-red voice-bolden)
    (ansi-color-green voice-smoothen)
    (ansi-color-yellow voice-lighten)
    (ansi-color-blue voice-smoothen-medium)
    (ansi-color-magenta voice-animate)
    (ansi-color-cyan voice-brighten)
    (ansi-color-white voice-monotone)
    (ansi-color-bright-black voice-monotone-medium)
    (ansi-color-bright-red voice-bolden-extra)
    (ansi-color-bright-green voice-brighten)
    (ansi-color-bright-yellow voice-lighten-extra)
    (ansi-color-bright-blue voice-smoothen-extra)
    (ansi-color-bright-magenta voice-animate-extra)
    (ansi-color-bright-cyan voice-brighten-extra)
    (ansi-color-bright-white voice-bolden)
    (ansi-color-bold voice-bolden)
    (ansi-color-italic voice-smoothen)
    (ansi-color-underline voice-animate)
    (ansi-color-faint voice-monotone-extra))
  "Face-to-voice mapping for ANSI colors."
  :type '(repeat (list face symbol))
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-strip-ansi t
  "When non-nil, strip ANSI escape sequences before speaking output."
  :type 'boolean
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-strip-voice-properties t
  "When non-nil, strip voice properties when they change mid-word.
When nil, keep all face/voice properties for speech output."
  :type 'boolean
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-soundpack-playback 'sox
  "How to play ElMUD soundpack audio."
  :type '(choice
          (const :tag "Play soundpack audio with SoX" sox)
          (const :tag "Play soundpack audio with Emacspeak icons" emacspeak)
          (const :tag "Auto (prefer SoX when available)" auto))
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-soundpack-loop-categories '(ambience weather music)
  "Soundpack categories that should loop when using SoX playback."
  :type '(repeat (choice (const ambience) (const weather) (const music)))
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-soundpack-loop-use-repeat 'auto
  "Whether to use SoX's repeat effect for seamless looping.
When set to `auto', enable repeat only if the SoX binary advertises it."
  :type '(choice (const :tag "Auto-detect" auto)
                 (const :tag "Always use repeat" t)
                 (const :tag "Never use repeat" nil))
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-soundpack-loop-repeat-count 9999
  "Repeat count to pass to SoX when looping with the repeat effect."
  :type 'integer
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-soundpack-volumes
  '((effects . 1.0)
    (ambience . 1.0)
    (music . 1.0)
    (socials . 1.0)
    (combat . 1.0)
    (combatmusic . 1.0)
    (weather . 1.0))
  "Volume multipliers for soundpack categories."
  :type '(alist :key-type symbol :value-type number)
  :group 'emacspeak-elmud)

(defvar-local emacspeak-elmud-soundpack-volumes-local nil
  "Buffer-local soundpack volume multipliers.")

(defcustom emacspeak-elmud-pan-bleed 0.1
  "Amount of opposite-channel bleed for panned soundpack audio."
  :type 'number
  :group 'emacspeak-elmud)

(defcustom emacspeak-elmud-pan-center 0.7
  "Volume scalar for centered panned soundpack audio."
  :type 'number
  :group 'emacspeak-elmud)

(defvar emacspeak-elmud--soundpack-processes (make-hash-table :test 'equal)
  "Hash table of soundpack category processes.")

(defvar emacspeak-elmud--soundpack-current (make-hash-table :test 'equal)
  "Hash table of soundpack category current files.")

(defvar emacspeak-elmud--sphook-loop-processes (make-hash-table :test 'equal)
  "Hash table of $sphook loop processes keyed by id/path.")

(defvar emacspeak-elmud--sox-repeat-supported nil
  "Cached SoX repeat support detection.")

(defvar emacspeak-elmud--sox-repeat-checked nil
  "Non-nil once SoX repeat support has been checked.")

(defun emacspeak-elmud--sox-command ()
  "Return the SoX play command, or nil if unavailable."
  (cond
   ((and (boundp 'sox-play) (stringp sox-play) (not (string-empty-p sox-play)))
    sox-play)
   (t (executable-find "play"))))

(defun emacspeak-elmud--sox-repeat-supported-p ()
  "Return non-nil when the SoX binary advertises the repeat effect."
  (if emacspeak-elmud--sox-repeat-checked
      emacspeak-elmud--sox-repeat-supported
    (let ((sox (emacspeak-elmud--sox-command)))
      (setq emacspeak-elmud--sox-repeat-checked t)
      (setq emacspeak-elmud--sox-repeat-supported
            (if (not (stringp sox))
                nil
              (with-temp-buffer
                (let ((exit (call-process sox nil t nil "--help")))
                  (or (and (numberp exit)
                           (zerop exit)
                           (re-search-forward "\\brepeat\\b" nil t))
                      (re-search-forward "\\brepeat\\b" nil t)))))))
    emacspeak-elmud--sox-repeat-supported))

(defun emacspeak-elmud--soundpack-loop-args ()
  "Return SoX repeat args when loop mode should be seamless."
  (let ((use-repeat emacspeak-elmud-soundpack-loop-use-repeat))
    (when (cond
           ((eq use-repeat t) t)
           ((eq use-repeat 'auto) (emacspeak-elmud--sox-repeat-supported-p))
           (t nil))
      (list "repeat" (number-to-string emacspeak-elmud-soundpack-loop-repeat-count)))))

(defun emacspeak-elmud-stop-soundpack-category (category)
  "Stop any playing soundpack process for CATEGORY."
  (let ((proc (gethash category emacspeak-elmud--soundpack-processes)))
    (remhash category emacspeak-elmud--soundpack-processes)
    (remhash category emacspeak-elmud--soundpack-current)
    (when (and proc (process-live-p proc))
      (ignore-errors (kill-process proc)))))

(defun emacspeak-elmud-stop-all-soundpack ()
  "Stop all active soundpack processes."
  (let ((procs nil))
    (maphash
     (lambda (_category proc)
       (when proc
         (push proc procs)))
     emacspeak-elmud--soundpack-processes)
    (clrhash emacspeak-elmud--soundpack-processes)
    (clrhash emacspeak-elmud--soundpack-current)
    (dolist (proc procs)
      (when (and proc (process-live-p proc))
        (ignore-errors (kill-process proc)))))
  (maphash
   (lambda (_key proc)
     (when (and proc (process-live-p proc))
       (ignore-errors (kill-process proc))))
   emacspeak-elmud--sphook-loop-processes)
  (clrhash emacspeak-elmud--sphook-loop-processes)
  (dolist (proc (process-list))
    (let ((name (process-name proc)))
      (when (and (stringp name)
                 (string-prefix-p "ElMUD-SoX" name)
                 (process-live-p proc))
        (ignore-errors (kill-process proc))))))

(defun emacspeak-elmud--soundpack-refresh-category (category)
  "Restart CATEGORY if currently playing so volume changes apply."
  (let ((file (gethash category emacspeak-elmud--soundpack-current))
        (proc (gethash category emacspeak-elmud--soundpack-processes)))
    (when (and file proc (process-live-p proc))
      (emacspeak-elmud-stop-soundpack-category category)
      (when (and (stringp file) (file-exists-p file))
        (emacspeak-elmud--play-soundpack-file file))))
  (let (restart)
    (maphash
     (lambda (key proc)
       (let ((cat (and proc (process-get proc 'elmud-sphook-category)))
             (file (and proc (process-get proc 'elmud-sphook-file))))
         (when (and (eq cat category)
                    (stringp file)
                    (file-exists-p file))
           (push (list key file) restart))))
     emacspeak-elmud--sphook-loop-processes)
    (dolist (entry restart)
      (emacspeak-elmud--stop-sphook-loop (nth 0 entry))
      (emacspeak-elmud--start-sphook-loop (nth 0 entry) (nth 1 entry)))))

(defun emacspeak-elmud--voice-props-at (text pos)
  "Return the voice-relevant text properties at POS in TEXT."
  (list (get-text-property pos 'face text)
        (get-text-property pos 'font-lock-face text)
        (get-text-property pos 'personality text)))

(defun emacspeak-elmud--voice-props-change-p (text start end)
  "Return non-nil when voice properties change between START and END."
  (let ((base (emacspeak-elmud--voice-props-at text start))
        (pos (1+ start))
        (changed nil))
    (while (and (< pos end) (not changed))
      (unless (equal base (emacspeak-elmud--voice-props-at text pos))
        (setq changed t))
      (setq pos (1+ pos)))
    changed))

(defun emacspeak-elmud--strip-mixed-voice-properties (text)
  "Strip voice properties in TEXT for words with mid-word changes."
  (let ((pos 0)
        (len (length text)))
    (while (and (< pos len)
                (string-match "\\(?:\\sw\\|\\s_\\)+" text pos))
      (let ((start (match-beginning 0))
            (end (match-end 0)))
        (when (and (< start end)
                   (emacspeak-elmud--voice-props-change-p text start end))
          (remove-text-properties
           start end '(face nil font-lock-face nil personality nil) text))
        (setq pos end)))
    text))

(defun emacspeak-elmud--clean-output (output)
  "Normalize OUTPUT for speech."
  (when (and (stringp output)
             emacspeak-elmud-strip-ansi
             (string-match-p ansi-color-control-seq-regexp output))
    (setq output (ansi-color-filter-apply output)))
  (when (and (stringp output) emacspeak-elmud-strip-voice-properties)
    (setq output (emacspeak-elmud--strip-mixed-voice-properties output)))
  output)

(defun emacspeak-elmud--speak-output (output)
  "Speak MUD OUTPUT according to `emacspeak-elmud-speak-output'."
  (when (and (stringp output) (string-match-p "\\S-" output))
    (setq output (emacspeak-elmud--clean-output output))
    (pcase emacspeak-elmud-speak-output
      ('queue (let ((dtk-stop-immediately nil))
                (dtk-speak output)))
      ('speak (dtk-speak output))
      (_ nil))))

(defun emacspeak-elmud--speak-disconnect (event)
  "Speak MUD disconnect EVENT."
  (dtk-speak (format "MUD connection %s" (string-trim event))))

(defun emacspeak-elmud--stop-soundpack-on-disconnect (_event)
  "Stop all soundpack audio when disconnecting from a MUD."
  (emacspeak-elmud-stop-all-soundpack))

(defun emacspeak-elmud--stop-soundpack-on-kill ()
  "Stop all soundpack audio when killing an ElMUD buffer."
  (emacspeak-elmud-stop-all-soundpack))

(defun emacspeak-elmud--resolve-sound (sound)
  "Return SOUND resolved to a single icon symbol."
  (if (and (listp sound) sound)
      (nth (random (length sound)) sound)
    sound))

(defun emacspeak-elmud--soundpack-icon-p (icon)
  "Return non-nil when ICON looks like an ElMUD soundpack icon."
  (and (symbolp icon)
       (string-prefix-p "elmud-soundpack-" (symbol-name icon))))

(defun emacspeak-elmud--soundpack-use-sox-p ()
  "Return non-nil when soundpack audio should use SoX."
  (pcase emacspeak-elmud-soundpack-playback
    ('sox t)
    ('emacspeak nil)
    ('auto (emacspeak-elmud--sox-command))
    (_ (emacspeak-elmud--sox-command))))

(defun emacspeak-elmud--maybe-upload-icon (icon)
  "Ensure ICON is uploaded when Emacspeak uses pactl."
  (when (and (symbolp icon)
             (fboundp 'elmud--soundpack-maybe-upload-sample)
             (boundp 'emacspeak-sounds-cache))
    (let ((file (gethash icon emacspeak-sounds-cache)))
      (when file
        (when (fboundp 'elmud--soundpack-validate-sound)
          (elmud--soundpack-validate-sound file 'play))
        (unless (and (emacspeak-elmud--soundpack-icon-p icon)
                     (emacspeak-elmud--soundpack-use-sox-p))
          (elmud--soundpack-maybe-upload-sample icon file))))))

(defun emacspeak-elmud--play-file (file)
  "Play FILE directly using SoX when available."
  (when (and (stringp file) (file-exists-p file))
    (let ((sox (emacspeak-elmud--sox-command)))
      (when (stringp sox)
        (let ((process-connection-type nil))
          (start-process "ElMUD-SoX" nil sox "-q" file))))))

(defun emacspeak-elmud--soundpack-category-for-file (file)
  "Return category symbol for FILE, or nil."
  (cond
   ((string-match-p "/ambi\\(?:ance\\|ence\\)s?/" file) 'ambience)
   ((string-match-p "/weather_ambience/" file) 'weather)
   ((string-match-p "/music/" file) 'music)
   (t nil)))

(defun emacspeak-elmud--soundpack-volume-category (file)
  "Return the volume category for FILE."
  (cond
   ((string-match-p "/music/.*combat_song_" file) 'combatmusic)
   ((string-match-p "/music/" file) 'music)
   ((string-match-p "/weather_ambience/" file) 'weather)
   ((string-match-p "/ambi\\(?:ance\\|ence\\)s?/" file) 'ambience)
   ((string-match-p "/socials/" file) 'socials)
   ((string-match-p "/channels/" file) 'effects)
   ((string-match-p "/combat/" file) 'combat)
   (t 'effects)))

(defun emacspeak-elmud--soundpack-volumes-current ()
  "Return the active soundpack volume alist."
  (or emacspeak-elmud-soundpack-volumes-local
      emacspeak-elmud-soundpack-volumes))

(defun emacspeak-elmud--soundpack-volume (file)
  "Return volume multiplier for FILE."
  (let* ((category (emacspeak-elmud--soundpack-volume-category file))
         (entry (assoc category (emacspeak-elmud--soundpack-volumes-current)))
         (value (and entry (cdr entry))))
    (if (and (numberp value) (>= value 0))
        value
      1.0)))

(defun emacspeak-elmud--ensure-local-volumes ()
  "Ensure buffer-local volumes exist when in an ElMUD buffer."
  (when (and (boundp 'elmud-mud-info) elmud-mud-info)
    (unless emacspeak-elmud-soundpack-volumes-local
      (setq-local emacspeak-elmud-soundpack-volumes-local
                  (copy-tree emacspeak-elmud-soundpack-volumes)))))

(defun emacspeak-elmud-soundpack-set-volume (category value)
  "Set volume VALUE for CATEGORY."
  (interactive
   (let* ((cats (mapcar (lambda (entry) (symbol-name (car entry)))
                        (emacspeak-elmud--soundpack-volumes-current)))
          (choice (completing-read "Category: " cats nil t))
          (current (or (cdr (assoc (intern choice)
                                   (emacspeak-elmud--soundpack-volumes-current)))
                       1.0))
          (value (read-number "Volume multiplier: " current)))
     (list (intern choice) value)))
  (emacspeak-elmud--ensure-local-volumes)
  (let ((vols (emacspeak-elmud--soundpack-volumes-current)))
    (setf (alist-get category vols) value)
    (if (local-variable-p 'emacspeak-elmud-soundpack-volumes-local)
        (setq emacspeak-elmud-soundpack-volumes-local vols)
      (setq emacspeak-elmud-soundpack-volumes vols)
      (customize-save-variable 'emacspeak-elmud-soundpack-volumes
                               emacspeak-elmud-soundpack-volumes)))
  (emacspeak-elmud--soundpack-refresh-category category)
  (message "ElMUD volume %s set to %.2f" category value))

(defun emacspeak-elmud-soundpack-adjust-volume (category delta)
  "Adjust CATEGORY volume by DELTA."
  (interactive
   (let* ((cats (mapcar (lambda (entry) (symbol-name (car entry)))
                        (emacspeak-elmud--soundpack-volumes-current)))
          (choice (completing-read "Category: " cats nil t))
          (delta (read-number "Delta: " 0.1)))
     (list (intern choice) delta)))
  (emacspeak-elmud--ensure-local-volumes)
  (let* ((vols (emacspeak-elmud--soundpack-volumes-current))
         (current (or (cdr (assoc category vols)) 1.0))
         (new (max 0.0 (+ current delta))))
    (setf (alist-get category vols) new)
    (if (local-variable-p 'emacspeak-elmud-soundpack-volumes-local)
        (setq emacspeak-elmud-soundpack-volumes-local vols)
      (setq emacspeak-elmud-soundpack-volumes vols)
      (customize-save-variable 'emacspeak-elmud-soundpack-volumes
                               emacspeak-elmud-soundpack-volumes))
    (emacspeak-elmud--soundpack-refresh-category category)
    (message "ElMUD volume %s now %.2f" category new)))

(defun emacspeak-elmud--soundpack-loop-category-p (category)
  "Return non-nil when CATEGORY should loop."
  (memq category emacspeak-elmud-soundpack-loop-categories))

(defun emacspeak-elmud--current-pan ()
  "Return the current pan hint for soundpack playback."
  (when (boundp 'elmud--soundpack-pan)
    elmud--soundpack-pan))

(defun emacspeak-elmud--sox-pan-args (pan)
  "Return SoX args to pan a mono file according to PAN."
  (let ((bleed emacspeak-elmud-pan-bleed)
        (center emacspeak-elmud-pan-center))
    (pcase pan
      ('left (list "remix" "1v1" (format "1v%g" bleed)))
      ('right (list "remix" (format "1v%g" bleed) "1v1"))
      ('center (list "remix" (format "1v%g" center) (format "1v%g" center)))
      ((pred numberp)
       (if (> pan 0)
           (list "remix" (format "1v%g" bleed) "1v1")
         (if (< pan 0)
             (list "remix" "1v1" (format "1v%g" bleed))
           (list "remix" (format "1v%g" center) (format "1v%g" center)))))
      (_ nil))))

(defun emacspeak-elmud--play-soundpack-file (file)
  "Play soundpack FILE, managing category overlap when applicable."
  (let ((category (emacspeak-elmud--soundpack-category-for-file file)))
    (if (not category)
        (let* ((pan (emacspeak-elmud--current-pan))
               (pan-args (emacspeak-elmud--sox-pan-args pan))
               (volume (emacspeak-elmud--soundpack-volume file))
               (vol-args (when (and (numberp volume) (not (= volume 1.0)))
                           (list "vol" (format "%g" volume)))))
          (let ((sox (emacspeak-elmud--sox-command)))
            (when (stringp sox)
              (let ((process-connection-type nil))
                (apply #'start-process "ElMUD-SoX" nil sox "-q" file
                       (append pan-args vol-args))))))
      (let ((current (gethash category emacspeak-elmud--soundpack-current))
            (proc (gethash category emacspeak-elmud--soundpack-processes)))
        (if (and current (string= current file)
                 proc (process-live-p proc))
            nil
          (when (and proc (process-live-p proc))
            (ignore-errors (kill-process proc)))
          (let ((sox (emacspeak-elmud--sox-command)))
            (when (stringp sox)
              (let* ((process-connection-type nil)
                     (pan (emacspeak-elmud--current-pan))
                     (pan-args (emacspeak-elmud--sox-pan-args pan))
                     (volume (emacspeak-elmud--soundpack-volume file))
                     (vol-args (when (and (numberp volume) (not (= volume 1.0)))
                                 (list "vol" (format "%g" volume))))
                     (loop (emacspeak-elmud--soundpack-loop-category-p category))
                     (loop-args (and loop (emacspeak-elmud--soundpack-loop-args)))
                     (new-proc (apply #'start-process "ElMUD-SoX" nil sox "-q" file
                                      (append pan-args vol-args loop-args))))
                (puthash category file emacspeak-elmud--soundpack-current)
                (puthash category new-proc emacspeak-elmud--soundpack-processes)
                (set-process-sentinel
                 new-proc
                 (lambda (process _event)
                   (when (memq (process-status process) '(exit signal))
                     (when (eq (gethash category emacspeak-elmud--soundpack-processes)
                               process)
                       (let ((loop (emacspeak-elmud--soundpack-loop-category-p category))
                             (file-current (gethash category emacspeak-elmud--soundpack-current))
                             (loop-args (and (emacspeak-elmud--soundpack-loop-category-p category)
                                             (emacspeak-elmud--soundpack-loop-args))))
                         (if (and loop file-current (string= file-current file))
                             (when (and (stringp sox) (file-exists-p file))
                               (let* ((process-connection-type nil)
                                      (new-proc (apply #'start-process "ElMUD-SoX" nil sox "-q" file
                                                       (append pan-args vol-args loop-args))))
                                 (puthash category new-proc emacspeak-elmud--soundpack-processes)
                                 (set-process-sentinel new-proc (process-sentinel process))))
                           (remhash category emacspeak-elmud--soundpack-processes)))))))))))))))

(defun emacspeak-elmud--play-icon (icon)
  "Play ICON, falling back to direct file playback if needed."
  (let* ((soundpack-file (and (emacspeak-elmud--soundpack-icon-p icon)
                              (boundp 'emacspeak-sounds-cache)
                              (gethash icon emacspeak-sounds-cache)))
         (loop-category (and soundpack-file
                             (emacspeak-elmud--soundpack-category-for-file soundpack-file)))
         (loop-ok (and loop-category
                       (emacspeak-elmud--soundpack-loop-category-p loop-category)
                       (emacspeak-elmud--sox-command))))
    (cond
     (loop-ok
      (emacspeak-elmud--play-soundpack-file soundpack-file))
     ((and (emacspeak-elmud--soundpack-icon-p icon)
           (emacspeak-elmud--soundpack-use-sox-p)
           (boundp 'emacspeak-sounds-cache))
      (if (and soundpack-file (file-exists-p soundpack-file))
          (emacspeak-elmud--play-soundpack-file soundpack-file)
        (emacspeak-icon icon)))
     ((and (symbolp icon)
           (fboundp 'elmud--soundpack-pulse-too-large-p)
           (elmud--soundpack-pulse-too-large-p icon)
           (boundp 'emacspeak-sounds-cache))
      (let ((file (gethash icon emacspeak-sounds-cache)))
        (emacspeak-elmud--play-soundpack-file file)))
     (t
     (emacspeak-icon icon)))))

(defun emacspeak-elmud--sphook-loop-key (event sound)
  "Return a stable key for $sphook EVENT/SOUND loops."
  (or (plist-get event :id)
      (plist-get event :path)
      (and (symbolp sound) (symbol-name sound))))

(defun emacspeak-elmud--stop-sphook-loop (key)
  "Stop any $sphook loop process for KEY."
  (let ((proc (and key (gethash key emacspeak-elmud--sphook-loop-processes))))
    (when key
      (remhash key emacspeak-elmud--sphook-loop-processes))
    (when (and proc (process-live-p proc))
      (ignore-errors (kill-process proc)))
    nil))

(defun emacspeak-elmud--start-sphook-loop (key file)
  "Start a looping SoX playback for FILE under KEY."
  (let ((sox (emacspeak-elmud--sox-command)))
    (when (and (stringp file)
               (file-exists-p file)
               (stringp sox))
      (let* ((process-connection-type nil)
             (category (emacspeak-elmud--soundpack-volume-category file))
             (volume (emacspeak-elmud--soundpack-volume file))
             (vol-args (when (and (numberp volume) (not (= volume 1.0)))
                         (list "vol" (format "%g" volume))))
             (loop-args (emacspeak-elmud--soundpack-loop-args))
             (proc (apply #'start-process "ElMUD-SoX-Loop" nil sox "-q" file
                          (append vol-args loop-args))))
        (process-put proc 'elmud-sphook-file file)
        (process-put proc 'elmud-sphook-category category)
        (puthash key proc emacspeak-elmud--sphook-loop-processes)
        (set-process-sentinel
         proc
         (lambda (process _event)
           (when (memq (process-status process) '(exit signal))
             (when (and key
                        (eq (gethash key emacspeak-elmud--sphook-loop-processes) process)
                        (file-exists-p file)
                        (stringp sox))
               (let ((process-connection-type nil))
                 (emacspeak-elmud--start-sphook-loop key file))))))))))

(defun emacspeak-elmud--handle-trigger (trigger)
  "Handle ElMUD TRIGGER events for speech output."
  (when (eq (elmud-trigger-action trigger) 'sound)
    (let ((sound (emacspeak-elmud--resolve-sound
                  (elmud-trigger-sound trigger))))
      (when sound
        (emacspeak-elmud--maybe-upload-icon sound)
        (emacspeak-elmud--play-icon sound)))))

(defun emacspeak-elmud--handle-msdp-trigger (trigger sound)
  "Handle MSDP TRIGGER events for speech output."
  (let* ((icon (or sound (elmud-msdp-trigger-sound trigger)))
         (resolved (emacspeak-elmud--resolve-sound icon)))
    (when resolved
      (emacspeak-elmud--maybe-upload-icon resolved)
      (emacspeak-elmud--play-icon resolved))))

(defun emacspeak-elmud--handle-msp (event sound)
  "Handle MSP EVENT with SOUND for speech output."
  (when (symbolp sound)
    (emacspeak-elmud--maybe-upload-icon sound)
    (emacspeak-elmud--play-icon sound)))

(defun emacspeak-elmud--handle-sphook (event sound)
  "Handle $sphook EVENT with SOUND for speech output."
  (let ((action (plist-get event :action)))
    (pcase action
      ('stop
       (let* ((resolved (and (symbolp sound)
                             (emacspeak-elmud--resolve-sound sound)))
              (key (emacspeak-elmud--sphook-loop-key event resolved))
              (file (and resolved
                         (boundp 'emacspeak-sounds-cache)
                         (gethash resolved emacspeak-sounds-cache)))
              (path (or file (plist-get event :path)))
              (category (and (stringp path)
                             (emacspeak-elmud--soundpack-category-for-file path))))
         (emacspeak-elmud--stop-sphook-loop key)
         (when (and category (fboundp 'emacspeak-elmud-stop-soundpack-category))
           (emacspeak-elmud-stop-soundpack-category category))))
      ('loop
       (let* ((resolved (and (symbolp sound)
                             (emacspeak-elmud--resolve-sound sound)))
              (file (and resolved
                         (boundp 'emacspeak-sounds-cache)
                         (gethash resolved emacspeak-sounds-cache)))
              (key (emacspeak-elmud--sphook-loop-key event resolved)))
         (if (and key file
                  (emacspeak-elmud--sox-command)
                  (file-exists-p file))
             (progn
               (emacspeak-elmud--maybe-upload-icon resolved)
               (emacspeak-elmud--start-sphook-loop key file))
           (when (symbolp sound)
             (emacspeak-elmud--maybe-upload-icon sound)
             (emacspeak-elmud--play-icon sound)))))
      (_
       (when (symbolp sound)
         (emacspeak-elmud--maybe-upload-icon sound)
         (emacspeak-elmud--play-icon sound))))))

(defun emacspeak-elmud--setup ()
  "Enable voice lock and pronunciations in `elmud-mode'."
  (emacspeak-pronounce-refresh-pronunciations)
  (setq-local emacspeak-use-icons t)
  (setq voice-lock-mode t)
  (add-hook 'kill-buffer-hook #'emacspeak-elmud--stop-soundpack-on-kill nil t))

(with-eval-after-load 'elmud
  (voice-setup-add-map
   '(
     (elmud-prompt-face voice-animate)
     (elmud-system-face voice-monotone)
     (elmud-error-face voice-bolden-and-animate)
     (elmud-input-face voice-smoothen)))
  (voice-setup-add-map emacspeak-elmud-ansi-face-voice-alist)
  (add-hook 'elmud-mode-hook #'emacspeak-elmud--setup)
  (add-hook 'elmud-output-hook #'emacspeak-elmud--speak-output)
  (add-hook 'elmud-trigger-hook #'emacspeak-elmud--handle-trigger)
  (add-hook 'elmud-msdp-trigger-hook #'emacspeak-elmud--handle-msdp-trigger)
  (add-hook 'elmud-msp-hook #'emacspeak-elmud--handle-msp)
  (add-hook 'elmud-sphook-hook #'emacspeak-elmud--handle-sphook)
  (add-hook 'elmud-disconnect-hook #'emacspeak-elmud--speak-disconnect)
  (add-hook 'elmud-disconnect-hook #'emacspeak-elmud--stop-soundpack-on-disconnect))

(with-eval-after-load 'emacspeak-sounds
  (when (fboundp 'elmud--soundpack-sync)
    (elmud--soundpack-sync)))

(provide 'emacspeak-elmud)
;;; emacspeak-elmud.el ends here
