(() => {
  "use strict";

  const TYPING_DELAY_MS = 65;
  const LINE_DELAY_MS = 45;
  const PAUSE_BEFORE_TYPING_MS = 450;
  const PAUSE_AFTER_ANSWER_MS = 350;

  const terminal = document.getElementById("first-run");
  const config = document.getElementById("config");
  if (!terminal || !config) return;

  const networkAnswer = terminal.querySelector('[data-lights="profiles"]');
  const summary = terminal.querySelector("[data-summary]");
  const profiles = config.querySelector('[data-part="profiles"]');
  const sample = networkAnswer.textContent.split(" ");
  const choices = Array.from(terminal.querySelectorAll("[data-profile]"), makeChoice);
  let selected = new Set(sample);

  const transcript = Array.from(terminal.childNodes);
  const caret = document.createElement("span");
  caret.className = "caret";
  let currentRun = 0;

  showProfiles();
  document.getElementById("profile-hint").hidden = false;
  summary.setAttribute("aria-live", "polite");
  if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) addReplayButton();

  function makeChoice(row, index) {
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.profile = row.dataset.profile;
    button.value = row.dataset.profile === "none" ? "n" : String(index + 1);
    button.append(...row.childNodes);
    button.addEventListener("click", () => {
      if (button.value === "n") selected.clear();
      else if (selected.has(button.value)) selected.delete(button.value);
      else selected.add(button.value);
      showProfiles();
      profiles.classList.add("lit");
    });
    row.replaceWith(button);
    return button;
  }

  function showProfiles() {
    const enabled = choices.filter(button => selected.has(button.value));
    for (const button of choices) {
      const pressed = button.value === "n" ? selected.size === 0 : selected.has(button.value);
      button.setAttribute("aria-pressed", String(pressed));
    }
    const names = enabled.map(button => button.dataset.profile);
    names.push("homebrew");
    networkAnswer.textContent = enabled.map(button => button.value).join(" ") || "n";
    summary.textContent = names.join(" ");
    const list = JSON.stringify(names, null, 2).replaceAll("\n", "\n  ");
    profiles.textContent = `"profiles": ${list},`;
  }

  function addReplayButton() {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "replay";
    button.textContent = "Play setup";
    button.addEventListener("click", play);
    terminal.closest("figure").querySelector("figcaption").append(button);
  }

  async function play() {
    const run = ++currentRun;
    const isCurrent = () => run === currentRun;
    selected = new Set(sample);
    showProfiles();
    terminal.parentElement.style.minHeight = `${terminal.parentElement.offsetHeight}px`;
    terminal.inert = true;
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
    terminal.replaceChildren(...transcript, caret);
    terminal.inert = false;
    config.classList.remove("replaying");
    terminal.parentElement.style.removeProperty("min-height");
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
    if (partName && isCurrent()) config.querySelector(`[data-part="${partName}"]`).classList.add("lit");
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
