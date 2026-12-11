(() => {
  "use strict";

  const TYPING_DELAY_MS = 65;
  const LINE_DELAY_MS = 45;
  const PAUSE_BEFORE_TYPING_MS = 450;
  const PAUSE_AFTER_ANSWER_MS = 350;

  const terminal = document.getElementById("first-run");
  const config = document.getElementById("config");
  const prefersReducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (!terminal || !config || prefersReducedMotion) return;

  const transcript = Array.from(terminal.childNodes);
  const caret = document.createElement("span");
  caret.className = "caret";
  let currentRun = 0;

  terminal.parentElement.style.minHeight = `${terminal.parentElement.offsetHeight}px`;
  addReplayButton();
  playWhenSeen();

  function playWhenSeen() {
    const observer = new IntersectionObserver(([entry]) => {
      if (!entry.isIntersecting) return;
      observer.disconnect();
      play();
    }, { threshold: 0.35 });
    observer.observe(terminal);
  }

  function addReplayButton() {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "replay";
    button.textContent = "Replay";
    button.addEventListener("click", play);
    terminal.closest("figure").querySelector("figcaption").append(button);
  }

  async function play() {
    const run = ++currentRun;
    const isCurrent = () => run === currentRun;
    terminal.replaceChildren(caret);
    config.classList.add("replaying");
    config.querySelectorAll(".lit").forEach((part) => part.classList.remove("lit"));

    for (const node of transcript) {
      if (node.nodeName === "KBD") {
        await typeAnswer(node, isCurrent);
      } else {
        await printOutput(node, isCurrent);
      }
      if (!isCurrent()) return;
    }
    config.classList.remove("replaying");
  }

  async function typeAnswer(answer, isCurrent) {
    const typed = answer.cloneNode(false);
    caret.before(typed);
    await wait(PAUSE_BEFORE_TYPING_MS);
    for (const character of answer.textContent) {
      if (!isCurrent()) return;
      typed.append(character);
      await wait(TYPING_DELAY_MS);
    }
    const partName = answer.dataset.lights;
    if (partName) config.querySelector(`[data-part="${partName}"]`).classList.add("lit");
    await wait(PAUSE_AFTER_ANSWER_MS);
  }

  async function printOutput(node, isCurrent) {
    if (node.nodeType !== Node.TEXT_NODE) {
      caret.before(node.cloneNode(true));
      return;
    }
    for (const line of node.textContent.split(/(?<=\n)/)) {
      if (!isCurrent()) return;
      caret.before(line);
      if (line.endsWith("\n")) await wait(LINE_DELAY_MS);
    }
  }

  function wait(milliseconds) {
    return new Promise((resolve) => setTimeout(resolve, milliseconds));
  }
})();
