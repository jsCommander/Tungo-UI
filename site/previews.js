// All positions use the original screenshot pixels, before responsive scaling.
function layer(image, x, y, width, height) {
  const element = document.createElement("canvas");
  element.width = width;
  element.height = height;
  element.setAttribute("aria-hidden", "true");
  const style = element.style;
  const w = Number(image.getAttribute("width"));
  const h = Number(image.getAttribute("height"));
  style.left = `${100 * x / w}%`;
  style.top = `${100 * y / h}%`;
  style.width = `${100 * width / w}%`;
  style.height = `${100 * height / h}%`;
  image.parentElement.append(element);
  return element.getContext("2d");
}

// One 10 s loop keeps the two reactions in sync, even after a tab resumes.
// Desktop (top): whiskers then typing. Phone (bottom): typing then coffee.
const clip = document.createElement("video");
clip.muted = true;
clip.playsInline = true;
clip.loop = true;

const previews = [...document.querySelectorAll(".preview img")].map(image => {
  const mobile = image.closest(".phone-preview");
  const frog = mobile ? layer(image, 70, 240, 280, 164) : layer(image, 522, 174, 264, 228);
  const stats = mobile ? layer(image, 282, 670, 90, 88) : layer(image, 414, 644, 602, 32);
  const positions = mobile
    ? [[87, 12], [87, 29], [87, 48], [87, 65], [87, 84]]
    : [[87, 12], [87, 29], [343, 12], [343, 29], [599, 12]];

  stats.font = "11px monospace";
  stats.textAlign = "right";
  stats.fillStyle = "#e5e9ec";
  function showTraffic(values) {
    positions.forEach(([x, y], i) => {
      // Extend the empty part of the same row under the changing value.
      stats.drawImage(image, mobile ? 220 : 365, (mobile ? 670 : 644) + y - 11,
        1, 15, x - 85, y - 11, 86, 15);
      stats.fillText(values[i], x, y);
    });
  }
  return {image, frog, sourceY: mobile ? 228 : 0, showTraffic};
});

function drawFrame() {
  for (const {image, frog, sourceY} of previews) {
    if (!visible.has(image)) continue;
    const {width, height} = frog.canvas;
    frog.drawImage(clip, 0, sourceY, width, height, 0, 0, width, height);
  }
  clip.requestVideoFrameCallback(drawFrame);
}

let seconds = 37 * 60 + 58;
let received = 384;
let sent = 62;
function updateTraffic() {
  const rx = 320 + Math.random() * 650;
  const tx = 20 + Math.random() * 65;
  received += rx / 1024;
  sent += tx / 1024;
  const time = new Date(++seconds * 1000).toISOString().slice(11, 19);
  const values = [`${rx.toFixed(1)} КиБ/с`, `${tx.toFixed(1)} КиБ/с`,
    `${received.toFixed(1)} МиБ`, `${sent.toFixed(1)} МиБ`, time];
  for (const preview of previews) {
    if (visible.has(preview.image) && preview.image.naturalWidth) preview.showTraffic(values);
  }
}

const toggle = document.querySelector(".preview-toggle");
const preference = matchMedia("(prefers-reduced-motion: reduce)");
let enabled = !preference.matches && !navigator.connection?.saveData;
const visible = new Set();
let timer;

function syncPlayback() {
  toggle.textContent = enabled ? "Остановить анимацию" : "Запустить анимацию";
  if (!enabled || !visible.size || document.hidden || clip.error) {
    clip.pause();
    clearInterval(timer);
    timer = undefined;
    return;
  }
  timer ??= setInterval(updateTraffic, 1000);
  if (!clip.src) {
    clip.src = "assets/frogs.mp4";
    clip.requestVideoFrameCallback(drawFrame);
  }
  clip.play().catch(error => {
    if (error.name === "NotAllowedError") {
      enabled = false;
      syncPlayback();
    }
  });
}

if (clip.requestVideoFrameCallback && clip.canPlayType("video/mp4")) {
  clip.addEventListener("error", () => {
    toggle.hidden = true;
    syncPlayback();
  });
  toggle.hidden = false;
  toggle.addEventListener("click", () => {
    enabled = !enabled;
    syncPlayback();
  });
  preference.addEventListener("change", () => {
    enabled = !preference.matches;
    syncPlayback();
  });
  document.addEventListener("visibilitychange", syncPlayback);
  const observer = new IntersectionObserver(entries => {
    for (const {target, isIntersecting} of entries) {
      if (isIntersecting) visible.add(target);
      else visible.delete(target);
    }
    syncPlayback();
  });
  for (const {image} of previews) observer.observe(image);
}
