"""A home folder for text_editor_test.py."""
import os, shutil
H = "/tmp/editor-home"; shutil.rmtree(H, ignore_errors=True); os.makedirs(H + "/Documents")
def put(name, data): open(f"{H}/Documents/{name}", "wb").write(data)
put("Notes.txt", "The quick brown fox jumps over the lazy dog.\nThe dog sleeps.\n\nA third paragraph about a dog, long enough to go on in the next line when the window is as narrow as it is at first, and then some.\n".encode())
put("Windows.txt", "Größe\r\nzweite Zeile\r\n".encode("cp1252")); put("Japanese.txt", "これは日本語の文章です。漢字とひらがなとカタカナ。\n".encode("cp932"))
put("code.py", b"def one():\n    if True:\n        return 1\n\ndef two():\n    return 2\n"); put("program.bin", bytes(range(256)) * 40)
put("big.txt", "".join(f"{i}: some words to make this line as long as lines usually are\n" for i in range(1, 160_001)).encode())
put("Letter.txt", "".join(f"Line {i} of a letter that is long enough for several pages.\n" for i in range(1, 301)).encode())
