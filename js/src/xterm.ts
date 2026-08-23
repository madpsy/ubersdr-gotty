import { Terminal, IDisposable } from "@xterm/xterm";
import { FitAddon } from "@xterm/addon-fit";
import { lib } from "libapps"


export class Xterm {
    elem: HTMLElement;
    term: Terminal;
    fitAddon: FitAddon;
    resizeListener: () => void;
    decoder: lib.UTF8Decoder;

    message: HTMLElement;
    messageTimeout: number;
    messageTimer: number;

    inputDisposable: IDisposable | null;
    resizeDisposable: IDisposable | null;
    selectionListener: (event: MouseEvent) => void;
    rightClickListener: (event: MouseEvent) => void;
    contextMenuListener: (event: MouseEvent) => void;
    lastCopyTime: number;


    constructor(elem: HTMLElement) {
        this.elem = elem;
        this.term = new Terminal({
            fontFamily: '"DejaVu Sans Mono", "Everson Mono", FreeMono, Menlo, Terminal, monospace, "Apple Symbols"',
            // Selecting text while the program inside has mouse reporting on
            // (tmux, vim, htop) needs a modifier: shift+drag everywhere, and
            // option+drag on macOS, which requires this option.
            macOptionClickForcesSelection: true,
        });
        this.fitAddon = new FitAddon();
        this.term.loadAddon(this.fitAddon);

        this.inputDisposable = null;
        this.resizeDisposable = null;

        this.message = elem.ownerDocument.createElement("div");
        this.message.className = "xterm-overlay";
        this.messageTimeout = 2000;

        this.resizeListener = () => {
            this.fitAddon.fit();
            this.term.scrollToBottom();
            this.showMessage(String(this.term.cols) + "x" + String(this.term.rows), this.messageTimeout);
        };

        // Handle title changes from terminal escape sequences
        this.term.onTitleChange((title: string) => {
            this.setWindowTitle(title);
        });

        this.lastCopyTime = 0;

        // Copy on select: with mouse reporting on, a selection can only be
        // made deliberately (shift+drag), so copying it is never a surprise.
        this.selectionListener = (event: MouseEvent) => {
            if (event.button === 0 && this.term.hasSelection()) {
                this.copySelection();
            }
        };

        // Right click copies the selection and keeps it highlighted. Both
        // listeners run on the capture phase, ahead of xterm's own right click
        // handling, which hides the selection to stage it for the browser's
        // context menu. Without a selection they do nothing, so the normal
        // browser menu is still available.
        this.rightClickListener = (event: MouseEvent) => {
            if (event.button !== 2 || !this.term.hasSelection()) {
                return;
            }
            event.preventDefault();
            event.stopPropagation();
            this.copySelection();
        };

        // Firefox suppresses contextmenu once mousedown is defaulted, Chrome
        // does not, so ignore a contextmenu that belongs to a copy we just did.
        this.contextMenuListener = (event: MouseEvent) => {
            if (!this.term.hasSelection()) {
                return;
            }
            event.preventDefault();
            event.stopPropagation();
            if (Date.now() - this.lastCopyTime > 500) {
                this.copySelection();
            }
        };

        this.term.open(elem);
        this.term.focus();
        elem.addEventListener("mouseup", this.selectionListener);
        elem.addEventListener("mousedown", this.rightClickListener, true);
        elem.addEventListener("contextmenu", this.contextMenuListener, true);
        this.resizeListener();
        window.addEventListener("resize", this.resizeListener);

        this.decoder = new lib.UTF8Decoder()
    };

    info(): { columns: number, rows: number } {
        return { columns: this.term.cols, rows: this.term.rows };
    };

    output(data: string) {
        this.term.write(this.decoder.decode(data));
    };

    showMessage(message: string, timeout: number) {
        this.message.className = "xterm-overlay";
        this.message.textContent = message;
        this.elem.appendChild(this.message);

        if (this.messageTimer) {
            clearTimeout(this.messageTimer);
        }
        if (timeout > 0) {
            this.messageTimer = setTimeout(() => {
                this.elem.removeChild(this.message);
            }, timeout);
        }
    };

    removeMessage(): void {
        if (this.message.parentNode == this.elem) {
            this.elem.removeChild(this.message);
        }
    }

    setWindowTitle(title: string) {
        // Check if we have a 'name' parameter in the URL - if so, use that instead
        const params = new URLSearchParams(window.location.search);
        const customName = params.get('name');

        if (customName) {
            // User specified a custom name, keep using it
            document.title = customName;
        } else {
            // No custom name, use the title from the terminal
            document.title = title;
        }
    };

    setPreferences(value: object) {
    };

    copySelection(): void {
        const text = this.term.getSelection();
        if (text.length === 0) {
            return;
        }
        this.lastCopyTime = Date.now();

        // navigator.clipboard is only available in secure contexts (https or
        // localhost), so fall back to a hidden textarea over plain http.
        if (window.isSecureContext && navigator.clipboard) {
            navigator.clipboard.writeText(text).then(() => {
                this.showCopiedMessage(text);
            }).catch(() => {
                if (this.copyViaTextarea(text)) {
                    this.showCopiedMessage(text);
                }
            });
        } else if (this.copyViaTextarea(text)) {
            this.showCopiedMessage(text);
        }
    };

    copyViaTextarea(text: string): boolean {
        const doc = this.elem.ownerDocument;
        const helper = doc.createElement("textarea");
        helper.style.position = "absolute";
        helper.style.left = "-9999px";
        helper.value = text;
        doc.body.appendChild(helper);
        helper.select();

        let copied = false;
        try {
            copied = doc.execCommand("copy");
        } catch (e) {
            copied = false;
        } finally {
            doc.body.removeChild(helper);
            this.term.focus();
        }
        return copied;
    };

    showCopiedMessage(text: string): void {
        const lines = text.split("\n").length;
        const summary = lines > 1 ? String(lines) + " lines" : String(text.length) + " characters";
        this.showMessage("Copied " + summary, 1000);
        // A small unobtrusive toast rather than the big centred size overlay.
        this.message.className = "xterm-overlay xterm-overlay-copied";
    };

    onInput(callback: (input: string) => void) {
        if (this.inputDisposable !== null) {
            this.inputDisposable.dispose();
        }
        this.inputDisposable = this.term.onData((data) => {
            callback(data);
        });

    };

    onResize(callback: (colmuns: number, rows: number) => void) {
        if (this.resizeDisposable !== null) {
            this.resizeDisposable.dispose();
        }
        this.resizeDisposable = this.term.onResize((data) => {
            callback(data.cols, data.rows);
        });
    };

    deactivate(): void {
        if (this.inputDisposable !== null) {
            this.inputDisposable.dispose();
            this.inputDisposable = null;
        }
        if (this.resizeDisposable !== null) {
            this.resizeDisposable.dispose();
            this.resizeDisposable = null;
        }
        this.term.blur();
    }

    reset(): void {
        this.removeMessage();
        this.term.clear();
    }

    close(): void {
        window.removeEventListener("resize", this.resizeListener);
        this.elem.removeEventListener("mouseup", this.selectionListener);
        this.elem.removeEventListener("mousedown", this.rightClickListener, true);
        this.elem.removeEventListener("contextmenu", this.contextMenuListener, true);
        this.deactivate();
        this.term.dispose();
    }
}
