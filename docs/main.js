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
  document.querySelectorAll('[data-download]').forEach((a) => a.setAttribute('title', a.dataset.download));
}

// 언어를 직접 고르면 기억해, 영어 첫 페이지가 브라우저 언어로 다시 보내지 않게 한다. 바깥을 누르면 메뉴를 닫는다.
document.querySelectorAll('.lang-menu').forEach((menu) => {
  menu.querySelectorAll('a[hreflang]').forEach((a) => a.addEventListener('click', () => { try { localStorage.setItem('gh-lang', a.hreflang); } catch (e) {} }));
  document.addEventListener('click', (e) => { if (menu.open && !menu.contains(e.target)) menu.open = false; });
  menu.addEventListener('keydown', (e) => { if (e.key === 'Escape') { menu.open = false; menu.querySelector('summary').focus(); } });
});

// 위 막대가 한 줄에 다 들어가지 않으면(긴 번역) 가운데 메뉴를 숨긴다.
(() => {
  const nav = document.querySelector('.nav');
  if (!nav) return;
  const links = nav.querySelector('.links');
  const fit = () => { nav.classList.remove('nav-tight'); if (links && links.scrollWidth > links.clientWidth + 1) nav.classList.add('nav-tight'); };
  fit();
  addEventListener('resize', fit);
  document.fonts && document.fonts.ready.then(fit);
})();
