const navigation = document.querySelector(".site-header nav");
const footer = document.querySelector(".site-footer");
const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

navigation.addEventListener("click", (event) => {
  const link = event.target.closest('a[href^="#"]');
  if (!link || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
    return;
  }

  const target = document.getElementById(link.hash.slice(1));
  if (!target) {
    return;
  }
  event.preventDefault();

  const page = document.scrollingElement;
  const viewportHeight = page.clientHeight;
  const bounds = target.getBoundingClientRect();
  // Tall sections start at the top so their heading is visible on a phone.
  const offset = Math.max(0, (viewportHeight - bounds.height) / 2);
  const destination = Math.max(0, window.scrollY + bounds.top - offset);
  const missingSpace = destination - (page.scrollHeight - viewportHeight);
  if (missingSpace > 0) {
    // Let the last section reach the center without adding permanent whitespace.
    const padding = parseFloat(getComputedStyle(footer).paddingBottom);
    footer.style.paddingBottom = `${padding + Math.ceil(missingSpace)}px`;
  }

  if (window.location.hash !== link.hash) {
    window.history.pushState(null, "", link.hash);
  }
  target.focus({preventScroll: true});
  window.scrollTo({top: destination, behavior: reducedMotion.matches ? "auto" : "smooth"});
});
