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


    constructor(elem: HTMLElement) {
        this.elem = elem;
        this.term = new Terminal({
            fontFamily: '"DejaVu Sans Mono", "Everson Mono", FreeMono, Menlo, Terminal, monospace, "Apple Symbols"',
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

        this.term.open(elem);
        this.term.focus();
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
        this.deactivate();
        this.term.dispose();
    }
}
