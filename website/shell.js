(() => {
  "use strict";

  const canvas = document.getElementById("shell");
  const context = canvas.getContext("2d");
  if (!context) {
    const fallback = new Image();
    fallback.src = "clam.webp";
    fallback.alt = "An open shell with a pearl";
    canvas.replaceWith(fallback);
    return;
  }

  const initialAngle = -24;
  const points = [];
  const pixels = context.createImageData(canvas.width, canvas.height);
  const energy = new Float32Array(pixels.width * pixels.height);
  const mode = document.getElementById("ascii");
  const scale = canvas.width / 600;
  let ascii = false;
  let angle = initialAngle;
  let drag;
  let frame;
  let intro;

  buildValve(true);
  buildValve(false);
  if (!location.hash && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
    const start = performance.now();
    function turnIntoView(now) {
      const remaining = Math.max(0, 1 - (now - start) / 1400);
      angle = initialAngle + 30 * remaining ** 3;
      draw();
      if (remaining > 0) intro = requestAnimationFrame(turnIntoView);
    }
    turnIntoView(start);
  } else {
    draw();
  }
  canvas.hidden = false;
  canvas.closest("figure").querySelector("figcaption").hidden = false;

  canvas.addEventListener("pointerdown", event => {
    if (!event.isPrimary || event.button !== 0) return;
    cancelAnimationFrame(intro);
    drag = { x: event.clientX, angle };
    canvas.setPointerCapture(event.pointerId);
  });
  canvas.addEventListener("pointermove", event => {
    if (drag && event.isPrimary) rotate(drag.angle + (event.clientX - drag.x) * 340 / canvas.clientWidth);
  });
  canvas.addEventListener("lostpointercapture", () => { drag = null; });
  canvas.addEventListener("keydown", event => {
    switch (event.key) {
      case "ArrowUp":
      case "ArrowRight": rotate(Math.min(180, angle + 10)); break;
      case "ArrowDown":
      case "ArrowLeft": rotate(Math.max(-180, angle - 10)); break;
      case "Home": rotate(-180); break;
      case "End": rotate(180); break;
      case "Enter": rotate(initialAngle); break;
      default: return;
    }
    event.preventDefault();
  });
  document.getElementById("reset").addEventListener("click", () => rotate(initialAngle));

  mode.addEventListener("click", () => {
    ascii = !ascii;
    mode.setAttribute("aria-pressed", String(ascii));
    draw();
  });

  function rotate(degrees) {
    cancelAnimationFrame(intro);
    angle = degrees > 180 || degrees < -180 ? ((degrees + 180) % 360 + 360) % 360 - 180 : degrees;
    if (!frame) frame = requestAnimationFrame(draw);
  }

  function buildValve(upper) {
    const tilt = upper ? 1.18 : -0.04;
    const rows = 125;
    for (let row = 1; row <= rows; row++) {
      const radius = row / rows;
      const count = Math.round(485 * radius);
      for (let index = 0; index < count; index++) {
        const ray = Math.PI * ((index + Math.random() * .62) / count - .5);
        const fan = Math.cos(ray);
        const rib = Math.cos(ray * 30);
        const length = 2 * radius * Math.pow(fan, .8) * (1 + .025 * rib);
        const x = 1.13 * length * Math.sin(ray);
        const reach = .89 * length * fan;
        const cup = .49 * Math.sin(Math.PI * radius) ** .82 * fan ** 1.6;
        const ridge = .055 * rib * radius ** .8 * fan;
        const depth = (upper ? 1 : -1) * (cup + ridge);
        const y = reach * Math.sin(tilt) + depth * Math.cos(tilt);
        const z = reach * Math.cos(tilt) - depth * Math.sin(tilt) - .85;
        const light = .5 + .5 * Math.sin(30 * ray + .9);
        const rim = row === rows || row === rows - 2;
        const bands = row % 6 === 0 ? 1.12 : .64;
        const brightness = rim ? 1 : (.34 + .66 * light ** 2) * (.35 + .65 * radius) * bands;
        const size = rim ? 1.5 : 1.1 + Math.random() * .61;
        points.push({ x, y, z, brightness, size });

        if (Math.random() < .12) {
          const scatter = .4 * Math.random() ** 3;
          points.push({
            x: x + scatter * (Math.random() - .5),
            y: y + scatter * (Math.random() - .5),
            z: z + scatter * (Math.random() - .5),
            size: .7 + Math.random() * .9,
            brightness: Math.random() * .65,
          });
        }
      }
    }
  }

  function draw() {
    frame = null;
    const turn = angle * Math.PI / 180;
    const sin = Math.sin(turn);
    const cos = Math.cos(turn);
    const up = Math.sin(.36);
    const forward = Math.cos(.36);
    const zoom = 196;
    context.setTransform(scale, 0, 0, scale, 0, 0);

    energy.fill(0);
    for (const { x, y, z, brightness, size } of points) {
      const depth = z * cos - x * sin;
      const horizontal = x * cos + z * sin;
      const vertical = y * forward - depth * up;
      const left = 300 + zoom * horizontal;
      const top = 351 - zoom * vertical;
      if (left < 2 || left > 598 || top < 2 || top > 498) continue;
      const light = brightness * (.97 + depth * .1);
      if (ascii) {
        const column = Math.floor(left / 5);
        const row = Math.floor(top / 8);
        energy[row * 120 + column] += light;
      } else {
        addDot(left * scale, top * scale, size, light);
      }
    }
    if (ascii) drawText();
    else drawPixels();

    context.globalAlpha = Math.min(1, (cos + 1) * 2);
    drawPearl(300 + zoom * .22 * sin, 351 - zoom * (.32 * forward - .22 * cos * up));
    context.globalAlpha = 1;
    canvas.setAttribute("aria-valuenow", Math.round(angle));
    canvas.setAttribute("aria-valuetext", Math.round(angle) + " degrees");
  }

  // Add light in one buffer so overlapping dots brighten without a canvas draw call per dot.
  function addDot(x, y, size, light) {
    const falloff = 1 / (size * size * 2.5);
    const left = Math.round(x) - 2;
    const top = Math.round(y) - 2;
    for (let row = top; row < top + 5; row++) {
      const intensity = 1 - (row - y) ** 2 * falloff;
      if (intensity <= 0) continue;
      for (let col = left; col < left + 5; col++) {
        const value = intensity - (col - x) ** 2 * falloff;
        if (value > 0) energy[row * pixels.width + col] += value * light;
      }
    }
  }

  function drawPixels() {
    const data = pixels.data;
    for (let i = 0; i < energy.length; i++) {
      const light = energy[i];
      const offset = i * 4;
      data[offset + 3] = 255 * light;
      if (!light) continue;
      data[offset] = 73 * Math.max(1, light);
      data[offset + 1] = 255;
      data[offset + 2] = 141 * Math.max(1, light);
    }
    context.putImageData(pixels, 0, 0);
  }

  function drawText() {
    context.clearRect(0, 0, 600, 500);
    context.fillStyle = "#75ffa3";
    context.font = "8px monospace";
    const chars = "·.:;+ox0#@";
    for (let i = 0; i < 120 * 63; i++) {
      const light = energy[i];
      if (!light) continue;
      context.globalAlpha = Math.min(1, .18 + light / 9);
      context.fillText(chars[Math.min(9, Math.floor(light / 1.65))], (i % 120) * 5, Math.floor(i / 120) * 8 + 8);
    }
  }

  function drawPearl(x, y) {
    const radius = 52;
    const halo = context.createRadialGradient(x, y, 0, x, y, radius * 3);
    halo.addColorStop(0, "#7bffadb3");
    halo.addColorStop(.38, "#28ff8050");
    halo.addColorStop(1, "#18ec6900");
    context.fillStyle = halo;
    context.fillRect(x - 150, y - 150, 300, 300);
    const sphere = context.createRadialGradient(x - 11, y - 14, 0, x, y, radius);
    sphere.addColorStop(0, "#fafff0");
    sphere.addColorStop(.43, "#e4fff2");
    sphere.addColorStop(.94, "#55ff90");
    sphere.addColorStop(1, "#cbffdc");
    context.beginPath();
    context.arc(x, y, radius, 0, 2 * Math.PI);
    context.fillStyle = sphere;
    context.fill();
    context.save();
    context.clip();
    context.fillStyle = "#005f3a48";
    for (let i = -radius; i < radius; i += 2.5) {
      context.fillRect(x - radius, y + i, 2 * radius, .7);
    }
    context.restore();
    context.beginPath();
    context.moveTo(x - 17, y - 10);
    context.lineTo(x - 6, y);
    context.lineTo(x - 17, y + 10);
    context.moveTo(x - 1, y + 11);
    context.lineTo(x + 17, y + 11);
    context.strokeStyle = "#062514";
    context.lineWidth = 4.5;
    context.stroke();
  }
})();
