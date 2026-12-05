// 사용 설명서: 지금 읽는 구역을 목차에 표시하고, 좁은 화면에서는 목차를 접어 둔다.
(() => {
  const toc = document.getElementById('toc');
  if (!toc) return;
  const current = toc.querySelector('.toc-current');
  const links = Array.from(toc.querySelectorAll('a[href^="#"]'));
  const sections = links
    .map((a) => document.getElementById(a.getAttribute('href').slice(1)))
    .filter(Boolean);

  // 넓은 화면에서는 늘 펼치고, 좁은 화면에서는 접어서 시작한다.
  const wide = window.matchMedia('(min-width: 1001px)');
  const syncOpen = () => { toc.open = wide.matches; };
  syncOpen();
  wide.addEventListener('change', syncOpen);

  // 좁은 화면에서 목차 항목을 고르면 목차를 닫는다.
  links.forEach((a) => a.addEventListener('click', () => { if (!wide.matches) toc.open = false; }));

  let active = null;
  const setActive = (index) => {
    const link = links[index];
    if (!link || link === active) return;
    if (active) active.removeAttribute('aria-current');
    link.setAttribute('aria-current', 'location');
    active = link;
    if (current) current.textContent = link.textContent;
    // 넓은 화면에서 목차가 길어 스크롤될 때 지금 항목이 보이게 한다(페이지는 움직이지 않음).
    if (wide.matches && toc.scrollHeight > toc.clientHeight) {
      const top = link.offsetTop;
      if (top < toc.scrollTop || top + link.offsetHeight > toc.scrollTop + toc.clientHeight) {
        toc.scrollTop = top - toc.clientHeight / 2;
      }
    }
  };

  const update = () => {
    // 구역 제목이 화면 위쪽 3분의 1쯤에 들어오면 그 구역으로 본다(고정 메뉴 막대 아래 기준).
    const offset = Math.max(wide.matches ? 140 : 180, Math.min(window.innerHeight * 0.35, 320));
    let index = 0;
    sections.forEach((section, i) => {
      if (section.getBoundingClientRect().top - offset <= 0) index = i;
    });
    // 맨 아래까지 내리면 마지막 구역을 고른다.
    if (window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 4) index = sections.length - 1;
    setActive(index);
  };

  let queued = false;
  const schedule = () => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => { queued = false; update(); });
  };
  window.addEventListener('scroll', schedule, { passive: true });
  window.addEventListener('resize', schedule);
  window.addEventListener('hashchange', schedule);
  update();
})();
