(() => {
  "use strict";

  drawTides();
  setUpMenu();
  setUpCopyButtons();

  function drawTides() {
    const tides = document.querySelector(".tides");
    for (let index = 0; index < 25; index++) {
      const line = document.createElementNS(tides.namespaceURI, "path");
      line.setAttribute("d", `M-20 ${198 + index * 4}
        C260 ${362 + index * 3} 415 ${160 + index * 4} 702 ${228 + index * 3}
        S1170 ${222 + index * 5} 1460 ${12 + index * 6}`);
      line.style.animationDelay = `${index * 28}ms`;
      tides.append(line);
    }
  }

  function setUpMenu() {
    const button = document.querySelector(".menu");
    const header = document.querySelector(".masthead");
    button.hidden = false;

    function toggle(open) {
      header.classList.toggle("expanded", open);
      button.setAttribute("aria-expanded", String(open));
    }

    button.addEventListener("click", () => toggle(!header.classList.contains("expanded")));
    document.addEventListener("click", event => {
      if (header.classList.contains("expanded") && !button.contains(event.target)) toggle(false);
    });
    header.addEventListener("focusout", event => {
      if (!header.contains(event.relatedTarget)) toggle(false);
    });
    header.addEventListener("keydown", event => {
      if (event.key === "Escape" && header.classList.contains("expanded")) {
        toggle(false);
        button.focus();
      }
    });
  }

  function setUpCopyButtons() {
    const notice = document.querySelector(".notice");
    let timeout;
    for (const button of document.querySelectorAll("[data-copy]")) {
      const source = button.querySelector("code");
      button.setAttribute("aria-label", `Copy ${source.textContent}`);

      button.addEventListener("click", async () => {
        clearTimeout(timeout);
        document.querySelector(".copied")?.classList.remove("copied");
        try {
          await navigator.clipboard.writeText(source.textContent);
          button.classList.add("copied");
          notice.textContent = "Command copied";
        } catch {
          window.getSelection().selectAllChildren(source);
          notice.textContent = "Copy the selected command manually";
        }
        timeout = setTimeout(() => {
          button.classList.remove("copied");
          notice.textContent = "";
        }, 2000);
      });
    }
  }
})();
