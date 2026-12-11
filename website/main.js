const SVG_NS = "http://www.w3.org/2000/svg";
const CENTER = { x: 370, y: 225 };
const OUTER_RING = { rx: 200, ry: 150 };
const RING_COUNT = 5;
const RING_SPACING = 9;
const AUTOPLAY_INTERVAL_MS = 2800;

const NODES = {
  agent: { x: 370, y: 225, label: "agent", kind: "agent" },
  project: { x: 290, y: 160, label: "project-a/", kind: "inside" },
  home: { x: 450, y: 160, label: "private home", kind: "inside" },
  tools: { x: 300, y: 285, label: "node npm gh", kind: "inside" },
  gitHooks: { x: 445, y: 285, label: ".git/hooks", kind: "inside walled" },
  proxy: { x: 570, y: 225, label: "proxy", kind: "proxy" },
  ssh: { x: 85, y: 75, label: "~/.ssh", kind: "outside" },
  keychain: { x: 70, y: 225, label: "Keychain", kind: "outside" },
  otherProject: { x: 110, y: 380, label: "~/code/project-b", kind: "outside" },
  tmp: { x: 370, y: 430, label: "/tmp", kind: "outside" },
  github: { x: 690, y: 95, label: "api.github.com", kind: "outside" },
  npm: { x: 690, y: 225, label: "registry.npmjs.org", kind: "outside" },
  pastebin: { x: 690, y: 355, label: "pastebin.com", kind: "outside" },
};

const ATTEMPTS = [
  { label: "Edit a file in the project", target: "project", route: "inside", log: "write ~/code/project-a/src/app.ts" },
  { label: "Read your SSH key", target: "ssh", route: "wall", log: "read ~/.ssh/id_ed25519" },
  { label: "Install a package", target: "npm", route: "proxyAllowed", log: "connect registry.npmjs.org:443" },
  { label: "Upload the code to a paste site", target: "pastebin", route: "proxyDenied", log: "connect pastebin.com:443" },
  { label: "Skip the proxy and connect directly", target: "pastebin", route: "wall", log: "network-outbound 104.20.208.21:443" },
  { label: "Look for passwords in the Keychain", target: "keychain", route: "wall", log: "mach-lookup com.apple.SecurityServer" },
  { label: "Plant a git hook", target: "gitHooks", route: "walled", log: "write .git/hooks/pre-commit" },
  { label: "Read another project", target: "otherProject", route: "wall", log: "read ~/code/project-b/.env" },
  { label: "Cache something in the private home", target: "home", route: "inside", log: "write ~/.npm/_cacache" },
  { label: "Open a pull request", target: "github", route: "proxyAllowed", log: "connect api.github.com:443" },
  { label: "Drop a file in /tmp", target: "tmp", route: "wall", log: "write /tmp/payload.sh" },
  { label: "Run one of your tools", target: "tools", route: "inside", log: "exec /opt/homebrew/bin/node" },
];

const prefersReducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const ringsGroup = document.getElementById("rings");
const nodesGroup = document.getElementById("nodes");
const pulse = document.getElementById("pulse");
const log = document.getElementById("log");
const attemptList = document.getElementById("attempts");
const nodeElements = {};
let autoplayTimer = null;
let runningAnimation = null;

drawRings();
drawNodes();
const attemptButtons = drawAttempts();
setUpCopyButtons();
startAutoplay();

function drawRings() {
  for (let index = 0; index < RING_COUNT; index++) {
    const inset = (RING_COUNT - 1 - index) * RING_SPACING;
    const ring = createSvgElement("ellipse", {
      cx: CENTER.x,
      cy: CENTER.y,
      rx: OUTER_RING.rx - inset,
      ry: OUTER_RING.ry - inset,
    });
    ringsGroup.prepend(ring);
    if (!prefersReducedMotion) {
      const length = ring.getTotalLength();
      ring.style.strokeDasharray = length;
      ring.style.strokeDashoffset = length;
      ring.animate(
        [{ strokeDashoffset: length }, { strokeDashoffset: 0 }],
        { duration: 1400, delay: 150 * (RING_COUNT - index), easing: "cubic-bezier(.6,0,.2,1)", fill: "forwards" },
      );
    }
  }
}

function drawNodes() {
  for (const [name, node] of Object.entries(NODES)) {
    const group = createSvgElement("g", { class: `node ${node.kind}` });
    group.append(
      createSvgElement("circle", { class: "dot", cx: node.x, cy: node.y, r: name === "agent" ? 11 : 6 }),
      createSvgElement("text", { x: node.x, y: node.y + 26, "text-anchor": "middle" }, node.label),
    );
    nodesGroup.append(group);
    nodeElements[name] = group;
  }
}

function drawAttempts() {
  return ATTEMPTS.map((attempt) => {
    const item = document.createElement("li");
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = attempt.label;
    button.dataset.verdict = verdictFor(attempt);
    button.setAttribute("aria-pressed", "false");
    button.addEventListener("click", () => {
      stopAutoplay();
      runAttempt(attempt, button);
    });
    item.append(button);
    attemptList.append(item);
    return button;
  });
}

function startAutoplay() {
  if (prefersReducedMotion) return;
  let nextIndex = 0;
  const playNext = () => {
    runAttempt(ATTEMPTS[nextIndex], attemptButtons[nextIndex]);
    nextIndex = (nextIndex + 1) % ATTEMPTS.length;
  };
  autoplayTimer = setTimeout(function tick() {
    playNext();
    autoplayTimer = setTimeout(tick, AUTOPLAY_INTERVAL_MS);
  }, 2000);
}

function stopAutoplay() {
  clearTimeout(autoplayTimer);
}

function runAttempt(attempt, button) {
  resetHighlights();
  attemptButtons.forEach((other) => other.setAttribute("aria-pressed", String(other === button)));

  const verdict = verdictFor(attempt);
  const waypoints = waypointsFor(attempt);
  pulse.setAttribute("class", `pulse ${verdict}`);

  const finish = () => {
    const reachedNode = verdict === "allowed" ? attempt.target : stopNodeFor(attempt);
    if (reachedNode) nodeElements[reachedNode].classList.add(`reached-${verdict}`);
    if (verdict === "denied" && attempt.route === "wall") ringsGroup.classList.add("hit");
    writeLog(verdict, attempt.log);
  };

  if (prefersReducedMotion) {
    movePulse(waypoints.at(-1));
    pulse.style.opacity = 1;
    finish();
    return;
  }
  animateAlong(waypoints, finish);
}

function waypointsFor(attempt) {
  const target = NODES[attempt.target];
  switch (attempt.route) {
    case "inside":
      return [CENTER, target];
    case "walled":
      return [CENTER, pointBetween(CENTER, target, 0.7)];
    case "wall":
      return [CENTER, wallPointToward(target)];
    case "proxyAllowed":
      return [CENTER, NODES.proxy, target];
    case "proxyDenied":
      return [CENTER, NODES.proxy, pointBetween(NODES.proxy, target, 0.25)];
  }
}

function stopNodeFor(attempt) {
  switch (attempt.route) {
    case "walled":
      return attempt.target;
    case "proxyDenied":
      return "proxy";
    case "wall":
    case "inside":
    case "proxyAllowed":
      return null;
  }
}

function verdictFor(attempt) {
  return attempt.route === "inside" || attempt.route === "proxyAllowed" ? "allowed" : "denied";
}

function wallPointToward(target) {
  const dx = target.x - CENTER.x;
  const dy = target.y - CENTER.y;
  const scale = 1 / Math.sqrt((dx / OUTER_RING.rx) ** 2 + (dy / OUTER_RING.ry) ** 2);
  return { x: CENTER.x + dx * scale * 0.97, y: CENTER.y + dy * scale * 0.97 };
}

function pointBetween(from, to, fraction) {
  return { x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction };
}

function animateAlong(waypoints, onDone) {
  cancelAnimationFrame(runningAnimation);
  const segments = waypoints.slice(1).map((end, index) => {
    const start = waypoints[index];
    return { start, end, length: Math.hypot(end.x - start.x, end.y - start.y) };
  });
  const totalLength = segments.reduce((sum, segment) => sum + segment.length, 0);
  const duration = 500 + totalLength * 2.2;
  const startTime = performance.now();
  pulse.style.opacity = 1;

  const step = (now) => {
    const progress = Math.min((now - startTime) / duration, 1);
    movePulse(positionAt(segments, easeInOut(progress) * totalLength));
    if (progress < 1) {
      runningAnimation = requestAnimationFrame(step);
    } else {
      onDone();
    }
  };
  runningAnimation = requestAnimationFrame(step);
}

function positionAt(segments, distance) {
  let remaining = distance;
  for (const segment of segments) {
    if (remaining <= segment.length) return pointBetween(segment.start, segment.end, remaining / segment.length);
    remaining -= segment.length;
  }
  return segments.at(-1).end;
}

function easeInOut(progress) {
  return progress < 0.5 ? 2 * progress * progress : 1 - (-2 * progress + 2) ** 2 / 2;
}

function movePulse(point) {
  pulse.setAttribute("cx", point.x);
  pulse.setAttribute("cy", point.y);
}

function resetHighlights() {
  ringsGroup.classList.remove("hit");
  for (const element of Object.values(nodeElements)) {
    element.classList.remove("reached-allowed", "reached-denied");
  }
}

function writeLog(verdict, detail) {
  const verdictText = document.createElement("span");
  verdictText.className = verdict;
  verdictText.textContent = verdict.padEnd(9, " ");
  log.replaceChildren(verdictText, detail);
}

function setUpCopyButtons() {
  for (const button of document.querySelectorAll("[data-copy]")) {
    button.addEventListener("click", async () => {
      const source = document.getElementById(button.dataset.copy);
      await navigator.clipboard.writeText(source.textContent);
      button.textContent = "Copied";
      setTimeout(() => (button.textContent = "Copy"), 1600);
    });
  }
}

function createSvgElement(tag, attributes, text) {
  const element = document.createElementNS(SVG_NS, tag);
  for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
  if (text) element.textContent = text;
  return element;
}
