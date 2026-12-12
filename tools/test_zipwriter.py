import struct, zipfile, io, binascii

# Transliteration of ZipArchive.write
def crc32(data):
    return binascii.crc32(data) & 0xFFFFFFFF

def write_zip(entries):
    out = bytearray(); central = bytearray(); offset = 0
    def u16(v):
        nonlocal central
    for name, data in entries:
        nb = name.encode(); crc = crc32(data); size = len(data)
        out += struct.pack('<I', 0x04034b50)
        out += struct.pack('<H', 20); out += struct.pack('<H', 0x800); out += struct.pack('<H', 0)
        out += struct.pack('<H', 0); out += struct.pack('<H', 0)
        out += struct.pack('<I', crc); out += struct.pack('<I', size); out += struct.pack('<I', size)
        out += struct.pack('<H', len(nb)); out += struct.pack('<H', 0)
        out += nb; out += data
        central += struct.pack('<I', 0x02014b50)
        central += struct.pack('<H', 20); central += struct.pack('<H', 20); central += struct.pack('<H', 0x800)
        central += struct.pack('<H', 0); central += struct.pack('<H', 0); central += struct.pack('<H', 0)
        central += struct.pack('<I', crc); central += struct.pack('<I', size); central += struct.pack('<I', size)
        central += struct.pack('<H', len(nb)); central += struct.pack('<H', 0); central += struct.pack('<H', 0)
        central += struct.pack('<H', 0); central += struct.pack('<H', 0); central += struct.pack('<I', 0)
        central += struct.pack('<I', offset)
        central += nb
        offset = len(out)
    cstart = len(out); out += central
    out += struct.pack('<I', 0x06054b50)
    out += struct.pack('<H',0); out += struct.pack('<H',0)
    out += struct.pack('<H', len(entries)); out += struct.pack('<H', len(entries))
    out += struct.pack('<I', len(central)); out += struct.pack('<I', cstart)
    out += struct.pack('<H', 0)
    return bytes(out)

blob = write_zip([('manifest.json', b'{"format":"moodify-backup"}'), ('settings.xml', b'<map/>'), ('library.json', b'{"songs":[]}')])
z = zipfile.ZipFile(io.BytesIO(blob))
print(z.namelist())
print(z.read('settings.xml'))
print('badfile:', z.testzip())
print('OK' if z.testzip() is None and z.read('manifest.json').startswith(b'{') else 'FAIL')
