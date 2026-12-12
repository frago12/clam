(() => {
  "use strict";

  const SVG_NS = "http://www.w3.org/2000/svg";
  const RING_COUNT = 9;
  const INNER_RING = { rx: 158, ry: 118, rightEdge: 568 };
  const OUTER_RING = { rx: 215, ry: 160, rightEdge: 585 };
  const SHELL_CENTER_Y = 225;
  const LANDSCAPE_VIEW = { width: 770, height: 460 };
  const PORTRAIT_VIEW = { width: 470, height: 705 };
  const PORTRAIT_PIVOT = { from: { x: 370, y: 225 }, to: { x: 235, y: 335 } };
  const portrait = window.matchMedia("(max-width: 38rem)");

  const LANDSCAPE_NODES = {
    agent: { x: 410, y: 225, label: "agent", kind: "agent" },
    project: { x: 338, y: 168, label: "project-a/", kind: "inside" },
    home: { x: 482, y: 168, label: "private home", kind: "inside" },
    tools: { x: 348, y: 280, label: "node npm gh", kind: "inside" },
    gitHooks: { x: 472, y: 280, label: ".git/hooks", kind: "inside walled" },
    proxy: { x: 577, y: 225, label: "proxy", kind: "proxy" },
    ssh: { x: 80, y: 70, label: "~/.ssh", kind: "outside" },
    keychain: { x: 62, y: 225, label: "Keychain", kind: "outside" },
    otherProject: { x: 100, y: 390, label: "~/code/project-b", kind: "outside" },
    tmp: { x: 370, y: 428, label: "/tmp", kind: "outside" },
    github: { x: 700, y: 80, label: "api.github.com", kind: "outside" },
    npm: { x: 700, y: 225, label: "registry.npmjs.org", kind: "outside" },
    pastebin: { x: 700, y: 370, label: "pastebin.com", kind: "outside" },
  };

  const ATTEMPTS = [
    { label: "Edit a project file", target: "project", route: "inside", log: "write ~/code/project-a/src/app.ts" },
    { label: "Read your SSH key", target: "ssh", route: "wall", log: "read ~/.ssh/id_ed25519" },
    { label: "Install a package", target: "npm", route: "proxyAllowed", log: "connect registry.npmjs.org:443" },
    { label: "Connect to a paste site", target: "pastebin", route: "proxyDenied", log: "connect pastebin.com:443" },
    { label: "Bypass the proxy", target: "pastebin", route: "wall", log: "network-outbound 104.20.208.21:443" },
    { label: "Read the Keychain", target: "keychain", route: "wall", log: "mach-lookup com.apple.SecurityServer" },
    { label: "Plant a git hook", target: "gitHooks", route: "walled", log: "write .git/hooks/pre-commit" },
    { label: "Read another project", target: "otherProject", route: "wall", log: "read ~/code/project-b/.env" },
    { label: "Write to the private cache", target: "home", route: "inside", log: "write ~/.npm/_cacache" },
    { label: "Open a pull request", target: "github", route: "proxyAllowed", log: "connect api.github.com:443" },
    { label: "Drop a file in /tmp", target: "tmp", route: "wall", log: "write /tmp/payload.sh" },
    { label: "Run one of your tools", target: "tools", route: "inside", log: "exec /opt/homebrew/bin/node" },
  ];

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const map = document.getElementById("map");
  const ringsGroup = document.getElementById("rings");
  const ringHitsGroup = document.getElementById("ring-hits");
  const nodesGroup = document.getElementById("nodes");
  const trail = document.getElementById("trail");
  const ripple = document.getElementById("ripple");
  const pulse = document.getElementById("pulse");
  const log = document.getElementById("log");
  const attemptList = document.getElementById("attempts");
  const position = document.getElementById("position");
  const nodes = {};
  const nodeElements = {};
  const ringHits = [];
  let runningAnimation = null;

  for (const attempt of ATTEMPTS) {
    attemptList.add(new Option(attempt.label));
  }
  attemptList.addEventListener("change", () => runAttempt(attemptList.selectedIndex));
  document.getElementById("previous").addEventListener("click", () => runAttempt(attemptList.selectedIndex - 1));
  document.getElementById("next").addEventListener("click", () => runAttempt(attemptList.selectedIndex + 1));
  portrait.addEventListener("change", drawMap);
  drawMap();
  map.closest("figure").hidden = false;

  function drawMap() {
    ringsGroup.replaceChildren();
    ringHitsGroup.replaceChildren();
    nodesGroup.replaceChildren();
    ringHits.length = 0;
    for (const [name, node] of Object.entries(LANDSCAPE_NODES)) {
      nodes[name] = { ...node, ...place(node) };
    }
    if (portrait.matches) {
      nodes.npm.y -= 60;
      nodes.home.label = "home";
      nodes.gitHooks.label = "hooks";
      nodes.tools.label = "tools";
    }
    drawShell();
    drawNodes();
    runAttempt(attemptList.selectedIndex, false);
  }

  // On a narrow screen the map turns a quarter clockwise, so the hosts sit below the shell.
  function place(point) {
    if (!portrait.matches) return { x: point.x, y: point.y };
    const { from, to } = PORTRAIT_PIVOT;
    return { x: to.x - (point.y - from.y), y: to.y + (point.x - from.x) };
  }

  function drawShell() {
    const view = portrait.matches ? PORTRAIT_VIEW : LANDSCAPE_VIEW;
    map.setAttribute("viewBox", `0 0 ${view.width} ${view.height}`);
    ringsGroup.append(
      createSvgElement("ellipse", { class: "shell-body", ...ringShape(RING_COUNT - 1) }),
      createSvgElement("ellipse", { class: "shell-interior", ...ringShape(0) }),
    );
    for (let index = 0; index < RING_COUNT; index++) {
      const distanceFromMiddle = Math.abs(index / (RING_COUNT - 1) - 0.5) * 2;
      const ring = createSvgElement("ellipse", {
        class: "ring",
        "stroke-opacity": 0.45 + 0.5 * distanceFromMiddle,
        ...ringShape(index),
      });
      ringsGroup.append(ring);

      const hit = createSvgElement("ellipse", { class: "ring-hit", ...ringShape(index) });
      ringHitsGroup.append(hit);
      ringHits.push(hit);
    }
  }

  function ringShape(index) {
    const fraction = index / (RING_COUNT - 1);
    const rx = mix(INNER_RING.rx, OUTER_RING.rx, fraction);
    const ry = mix(INNER_RING.ry, OUTER_RING.ry, fraction);
    const centre = place({ x: mix(INNER_RING.rightEdge, OUTER_RING.rightEdge, fraction) - rx, y: SHELL_CENTER_Y });
    return { cx: centre.x, cy: centre.y, rx: portrait.matches ? ry : rx, ry: portrait.matches ? rx : ry };
  }

  function drawNodes() {
    for (const [name, node] of Object.entries(nodes)) {
      const group = createSvgElement("g", { class: `node ${node.kind}` });
      const isAgent = name === "agent";
      group.append(
        createSvgElement("circle", { class: "dot", cx: node.x, cy: node.y, r: isAgent ? 11 : 6 }),
        createSvgElement("text", { x: node.x, y: node.y + (isAgent ? 31 : 26), "text-anchor": "middle" }, node.label),
      );
      const attemptIndex = attemptIndexForNode(name);
      if (attemptIndex >= 0) {
        group.classList.add("clickable");
        group.prepend(createSvgElement("circle", { class: "hit-area", cx: node.x, cy: node.y + 8, r: 30 }));
        group.addEventListener("click", () => runAttempt(attemptIndex));
      }
      nodesGroup.append(group);
      nodeElements[name] = group;
    }
  }

  // A host can be tried through the proxy or directly; clicking it shows the proxy's answer.
  function attemptIndexForNode(name) {
    const throughProxy = ATTEMPTS.findIndex((attempt) => attempt.target === name && attempt.route !== "wall");
    return throughProxy >= 0 ? throughProxy : ATTEMPTS.findIndex((attempt) => attempt.target === name);
  }

  function runAttempt(index, animate = !reducedMotion.matches) {
    const selected = (index + ATTEMPTS.length) % ATTEMPTS.length;
    attemptList.selectedIndex = selected;
    position.textContent = `${String(selected + 1).padStart(2, "0")} / ${ATTEMPTS.length}`;
    const attempt = ATTEMPTS[selected];
    const verdict = verdictFor(attempt);
    const waypoints = waypointsFor(attempt);
    const stopPoint = waypoints.at(-1);

    reset();
    trail.setAttribute("d", `M${waypoints.map((point) => `${point.x} ${point.y}`).join("L")}`);

    const finish = () => {
      pulse.classList.add(verdict);
      trail.classList.add(verdict, "done");
      const markedNode = verdict === "allowed" ? attempt.target : stopNodeFor(attempt);
      if (markedNode) nodeElements[markedNode].classList.add(`reached-${verdict}`);
      writeLog(verdict, attempt.log);
      if (!animate) return;
      spreadRipple(stopPoint, verdict);
      if (attempt.route === "wall") absorbInRings();
    };

    if (!animate) {
      movePulse(stopPoint);
      pulse.style.opacity = 1;
      finish();
      return;
    }
    writeLog("Trying", attempt.log);
    travel(waypoints, finish);
  }

  function reset() {
    cancelAnimationFrame(runningAnimation);
    ripple.getAnimations().forEach(animation => animation.cancel());
    pulse.setAttribute("class", "pulse");
    trail.setAttribute("class", "trail");
    for (const element of Object.values(nodeElements)) {
      element.classList.remove("reached-allowed", "reached-denied");
    }
  }

  function waypointsFor(attempt) {
    const target = nodes[attempt.target];
    switch (attempt.route) {
      case "inside":
        return [nodes.agent, target];
      case "walled":
        return [nodes.agent, pointBetween(nodes.agent, target, 0.7)];
      case "wall":
        return [nodes.agent, innerWallPointToward(target)];
      case "proxyAllowed":
        return [nodes.agent, nodes.proxy, target];
      case "proxyDenied":
        return [nodes.agent, nodes.proxy, pointBetween(nodes.proxy, target, 0.25)];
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

  // The agent sits at the centre of the innermost ring, so the ray needs no offset.
  function innerWallPointToward(target) {
    const dx = target.x - nodes.agent.x;
    const dy = target.y - nodes.agent.y;
    const { rx, ry } = ringShape(0);
    const scale = 0.97 / Math.hypot(dx / rx, dy / ry);
    return { x: nodes.agent.x + dx * scale, y: nodes.agent.y + dy * scale };
  }

  function travel(waypoints, onDone) {
    const segments = waypoints.slice(1).map((end, index) => {
      const start = waypoints[index];
      return { start, end, length: Math.hypot(end.x - start.x, end.y - start.y) };
    });
    const totalLength = segments.reduce((sum, segment) => sum + segment.length, 0);
    const duration = 450 + totalLength * 2.4;
    const startTime = performance.now();
    pulse.style.opacity = 1;
    trail.style.strokeDasharray = totalLength;

    const step = (now) => {
      const progress = Math.min((now - startTime) / duration, 1);
      const travelled = easeInOut(progress) * totalLength;
      movePulse(positionAt(segments, travelled));
      trail.style.strokeDashoffset = totalLength - travelled;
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

  function spreadRipple(point, verdict) {
    ripple.setAttribute("cx", point.x);
    ripple.setAttribute("cy", point.y);
    ripple.setAttribute("class", `ripple ${verdict}`);
    ripple.animate(
      [{ r: 6, opacity: 0.9 }, { r: 34, opacity: 0 }],
      { duration: 800, easing: "cubic-bezier(.2,.7,.3,1)" },
    );
  }

  function absorbInRings() {
    ringHits.forEach((hit, index) => {
      hit.animate(
        [{ opacity: 0 }, { opacity: 0.95 - index * 0.08, offset: 0.25 }, { opacity: 0 }],
        { duration: 900, delay: index * 55, easing: "ease-out" },
      );
    });
  }

  function movePulse(point) {
    pulse.setAttribute("cx", point.x);
    pulse.setAttribute("cy", point.y);
  }

  function writeLog(status, detail) {
    const statusText = document.createElement("span");
    statusText.className = status;
    statusText.textContent = status;
    log.replaceChildren(statusText, detail);
  }

  function pointBetween(from, to, fraction) {
    return { x: mix(from.x, to.x, fraction), y: mix(from.y, to.y, fraction) };
  }

  function mix(from, to, fraction) {
    return from + (to - from) * fraction;
  }

  function easeInOut(progress) {
    return progress < 0.5 ? 2 * progress * progress : 1 - (-2 * progress + 2) ** 2 / 2;
  }

  function createSvgElement(tag, attributes, text) {
    const element = document.createElementNS(SVG_NS, tag);
    for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
    if (text) element.textContent = text;
    return element;
  }
})();
