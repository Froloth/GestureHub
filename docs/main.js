// 스크롤하면 구역이 부드럽게 나타나고, 카드 위 커서를 따라 은은한 빛이 움직인다.
const io = new IntersectionObserver((entries) => {
  for (const e of entries) {
    if (e.isIntersecting) { e.target.classList.add('visible'); io.unobserve(e.target); }
  }
}, { threshold: 0.12, rootMargin: '0px 0px -40px 0px' });
document.querySelectorAll('.reveal').forEach((el) => io.observe(el));

document.querySelectorAll('.card').forEach((card) => {
  card.addEventListener('pointermove', (ev) => {
    const r = card.getBoundingClientRect();
    card.style.setProperty('--mx', `${ev.clientX - r.left}px`);
    card.style.setProperty('--my', `${ev.clientY - r.top}px`);
  });
});

// Mac이 아닌 기기에서는 내려받기 단추 옆에 안내를 붙인다.
if (!/Macintosh|Mac OS X/.test(navigator.userAgent)) {
  document.querySelectorAll('[data-download]').forEach((a) => a.setAttribute('title', 'macOS 26 이상, Apple Silicon Mac에서 실행됩니다'));
}
