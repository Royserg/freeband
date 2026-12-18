"""Independent Health form vector, docs/BIND.md §12.1. No account or network."""
from base64 import b64encode
from hashlib import sha1, sha256
from urllib.parse import urlencode


def b64(data):
    return b64encode(data).decode('ascii')


nonce = bytes(range(12))
key = sha256(bytes(range(16)) + nonce).digest()


def sign(fields):
    parts = ['POST', '/bind/hello', *(f'{k}={fields[k]}' for k in sorted(fields)), b64(key)]
    return b64(sha1('&'.join(parts).encode()).digest())


def stream():
    box = list(range(256))
    j = 0
    for i in range(256):
        j = (j + box[i] + key[i % len(key)]) % 256
        box[i], box[j] = box[j], box[i]
    i = j = 0
    while True:
        i = (i + 1) % 256
        j = (j + box[i]) % 256
        box[i], box[j] = box[j], box[i]
        yield box[(box[i] + box[j]) % 256]


cipher = stream()
for _ in range(1024):
    next(cipher)
plain = {'data': '{"mode":1,"model":"M2552B1"}'}
plain['rc4_hash__'] = sign(plain)
form = {k: b64(bytes(b ^ next(cipher) for b in v.encode())) for k, v in plain.items()}
form['signature'] = sign(form)
form['_nonce'] = b64(nonce)
print(urlencode(form), end='')
