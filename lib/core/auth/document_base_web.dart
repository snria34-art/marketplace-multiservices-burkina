import 'dart:js_interop';

@JS('document')
external _Document? get _document;

extension type _Document._(JSObject _) implements JSObject {
  external String? get baseURI;
}

/// `document.baseURI` : adresse absolue donnée par `<base href>`.
String? documentBaseUri() => _document?.baseURI;
