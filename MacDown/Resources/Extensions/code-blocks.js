// Studio style: a header with the language name and a Copy button above each
// fenced code block. Diagrams are left alone; their loaders replace the block.
(function () {
  var skip = { mermaid: true, 'vega-lite': true, vegalite: true, dot: true, graphviz: true };

  function copy(text) {
    var area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.opacity = '0';
    document.body.appendChild(area);
    var scrollX = window.scrollX, scrollY = window.scrollY;
    area.select();
    var copied = document.execCommand('copy');
    document.body.removeChild(area);
    window.scrollTo(scrollX, scrollY);
    return copied;
  }

  function decorate() {
    var blocks = document.querySelectorAll('pre > code[class*="language-"]');
    Array.prototype.forEach.call(blocks, function (code) {
      var pre = code.parentNode;
      var match = /language-([^\s]+)/.exec(code.className);
      var language = match ? match[1] : 'none';
      if (skip[language] || pre.parentNode.classList.contains('code-card')) return;

      var card = document.createElement('div');
      card.className = 'code-card';
      pre.parentNode.insertBefore(card, pre);

      var header = document.createElement('div');
      header.className = 'code-card-header';
      var label = document.createElement('span');
      var information = pre.getAttribute('data-information');
      label.textContent = information || (language === 'none' ? 'text' : language);
      var button = document.createElement('button');
      button.type = 'button';
      button.textContent = 'Copy';
      var reset;
      button.addEventListener('click', function () {
        button.textContent = copy(code.textContent) ? 'Copied' : 'Copy failed';
        clearTimeout(reset);
        reset = setTimeout(function () { button.textContent = 'Copy'; }, 1600);
      });
      header.appendChild(label);
      header.appendChild(button);
      card.appendChild(header);
      card.appendChild(pre);
    });
  }

  window.MacDownDecorate = decorate;   // For blocks added while you type.

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', decorate);
  } else {
    decorate();
  }
})();
