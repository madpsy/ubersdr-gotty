import { Hterm } from "./hterm";
import { Xterm } from "./xterm";
import { Terminal, WebTTY, protocols } from "./webtty";
import { ConnectionFactory } from "./websocket";

// @TODO remove these
declare var gotty_auth_token: string;
declare var gotty_term: string;

const elem = document.getElementById("terminal")

if (elem !== null) {
    var term: Terminal;
    if (gotty_term == "hterm") {
        term = new Hterm(elem);
    } else {
        term = new Xterm(elem);
    }
    const httpsEnabled = window.location.protocol == "https:";
    const url = (httpsEnabled ? 'wss://' : 'ws://') + window.location.host + window.location.pathname + 'ws';
    const args = window.location.search;
    const factory = new ConnectionFactory(url, protocols);
    const wt = new WebTTY(term, factory, args, gotty_auth_token);
    const closer = wt.open();

    // Show the help bubble on connect. The copy/paste hint is always useful;
    // the detach hint only applies to tmux backed sessions.
    const urlParams = new URLSearchParams(window.location.search);
    const helpBubble = document.getElementById('help-bubble');
    if (helpBubble) {
        const sessionHint = document.getElementById('help-session');
        if (sessionHint && urlParams.has('session')) {
            sessionHint.style.display = 'block';
        }
        helpBubble.style.display = 'block';

        // Hide after 7 seconds with fade out animation
        setTimeout(() => {
            helpBubble.classList.add('fade-out');
            setTimeout(() => {
                helpBubble.style.display = 'none';
            }, 500); // Wait for fade out animation to complete
        }, 7000);
    }

    window.addEventListener("unload", () => {
        closer();
        term.close();
    });
};
