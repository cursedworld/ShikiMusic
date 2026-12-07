final _sha256Hex = RegExp(r'^[a-f0-9]{64}$');

/// Checks the lowercase encoding used in file names and saved revisions.
bool isSha256Hex(String value) => _sha256Hex.hasMatch(value);
