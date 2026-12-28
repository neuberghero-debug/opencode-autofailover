document.querySelectorAll('pre').forEach((pre) => {
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'copy-button';
  button.textContent = 'Copy';
  button.setAttribute('aria-label', 'Copy command block');
  button.addEventListener('click', async () => {
    const code = pre.querySelector('code');
    const text = (code ? code.innerText : pre.innerText).trim();
    try {
      await navigator.clipboard.writeText(text);
      button.textContent = 'Copied';
    } catch {
      const range = document.createRange();
      range.selectNodeContents(pre);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      button.textContent = 'Selected';
    }
    window.setTimeout(() => {
      button.textContent = 'Copy';
    }, 1600);
  });
  pre.appendChild(button);
});

document.querySelectorAll('.menu-links a').forEach((link) => {
  link.addEventListener('click', () => {
    link.closest('details')?.removeAttribute('open');
  });
});
