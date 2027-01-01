import 'dart:js_interop';

@JS('document')
external _Document get _document;

@JS('window')
external _Window get _window;

extension type _Document._(JSObject _) implements JSObject {
  external _Element createElement(String tag);
  external _Element? get body;
  external void write(String html);
  external void close();
}

extension type _Element._(JSObject _) implements JSObject {
  external void setAttribute(String name, String value);
  external void click();
  external void remove();
  external void appendChild(_Element child);
}

extension type _Window._(JSObject _) implements JSObject {
  external _Window? open(String url, String target);
  external _Document get document;
}

/// Télécharge une image (adresse data:) sous le nom [fileName].
bool downloadDataUrl(String dataUrl, String fileName) {
  final link = _document.createElement('a');
  link.setAttribute('href', dataUrl);
  link.setAttribute('download', fileName);
  _document.body?.appendChild(link);
  link.click();
  link.remove();
  return true;
}

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Ouvre l'image seule dans un nouvel onglet et lance l'impression.
/// À appeler pendant l'appui (sinon le navigateur bloque l'onglet).
bool printImageDataUrl(String dataUrl, String title) {
  final win = _window.open('', '_blank');
  if (win == null) return false;
  final doc = win.document;
  doc.write(
    '<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8">'
    '<title>${_escape(title)}</title>'
    '<style>html,body{margin:0;height:100%}'
    'body{display:flex;align-items:center;justify-content:center}'
    'img{max-width:100%;max-height:100vh}</style></head>'
    '<body><img src="${_escape(dataUrl)}" '
    'onload="setTimeout(function(){window.print()},200)"></body></html>',
  );
  doc.close();
  return true;
}
