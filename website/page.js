(() => {
  "use strict";

  const prefersReducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  setUpCopyButtons();
  setUpDepthRail();
  if (!prefersReducedMotion) {
    revealHeadline();
    turnNacreWithPointer();
  }

  function setUpCopyButtons() {
    for (const button of document.querySelectorAll("[data-copy]")) {
      const source = button.dataset.copy ? document.getElementById(button.dataset.copy) : button.querySelector("code");
      const label = button.querySelector("[data-copy-label]") ?? button;
      const idleText = label.textContent;
      button.addEventListener("click", async () => {
        await navigator.clipboard.writeText(source.textContent);
        label.textContent = "Copied";
        setTimeout(() => (label.textContent = idleText), 1600);
      });
    }
  }

  // The pearl sinks along the rail as the page scrolls; each tick is a section.
  function setUpDepthRail() {
    const rail = document.querySelector(".depth");
    const links = Array.from(rail.querySelectorAll("a"));
    const sections = links.map((link) => document.querySelector(link.hash));
    let frameRequested = false;

    const update = () => {
      frameRequested = false;
      const probe = window.scrollY + window.innerHeight * 0.35;
      const tops = sections.map((section) => section.getBoundingClientRect().top + window.scrollY);
      const atBottom = window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 2;

      let currentIndex = Math.max(0, tops.findLastIndex((top) => top <= probe));
      let fractionToNext = 0;
      if (atBottom) {
        currentIndex = sections.length - 1;
      } else if (currentIndex < sections.length - 1) {
        fractionToNext = (probe - tops[currentIndex]) / (tops[currentIndex + 1] - tops[currentIndex]);
      }

      rail.style.setProperty("--depth", (currentIndex + fractionToNext) / (sections.length - 1));
      links.forEach((link, index) => {
        if (index === currentIndex) link.setAttribute("aria-current", "true");
        else link.removeAttribute("aria-current");
      });
    };

    const requestUpdate = () => {
      if (frameRequested) return;
      frameRequested = true;
      requestAnimationFrame(update);
    };
    window.addEventListener("scroll", requestUpdate, { passive: true });
    window.addEventListener("resize", requestUpdate);
    update();
  }

  function revealHeadline() {
    const headline = document.querySelector(".hero h1");
    const words = headline.textContent.trim().split(/\s+/);
    headline.setAttribute("aria-label", headline.textContent.trim());
    headline.replaceChildren(...words.flatMap((word, index) => {
      const mask = document.createElement("span");
      mask.className = "word";
      mask.setAttribute("aria-hidden", "true");
      const inner = document.createElement("span");
      inner.textContent = word;
      inner.style.setProperty("--word-index", index);
      mask.append(inner);
      return [mask, " "];
    }));
  }

  // Mother-of-pearl changes colour with the viewing angle; here the pointer is the viewer.
  function turnNacreWithPointer() {
    const ringGradient = document.getElementById("nacre-rings");
    let currentAngle = 120;
    let targetAngle = 120;
    let animating = false;

    const step = () => {
      currentAngle += (targetAngle - currentAngle) * 0.06;
      document.documentElement.style.setProperty("--nacre-angle", `${currentAngle}deg`);
      ringGradient.setAttribute("gradientTransform", `rotate(${currentAngle - 120} 370 225)`);
      animating = Math.abs(targetAngle - currentAngle) > 0.1;
      if (animating) requestAnimationFrame(step);
    };

    window.addEventListener("pointermove", (event) => {
      const horizontal = event.clientX / window.innerWidth - 0.5;
      const vertical = event.clientY / window.innerHeight - 0.5;
      targetAngle = 120 + horizontal * 140 + vertical * 60;
      if (!animating) {
        animating = true;
        requestAnimationFrame(step);
      }
    }, { passive: true });
  }
})();
