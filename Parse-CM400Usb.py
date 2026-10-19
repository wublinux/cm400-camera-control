"""Read the captured configuration only; does not open or control the camera."""
import json
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parent
data = (ROOT / 'cm400-usb-config.bin').read_bytes()
result = {'Source': 'USB GET_DESCRIPTOR capture', 'Interfaces': [], 'Formats': [], 'ControlBitmaps': {}}
interface = None
encoding = None
offset = 0

while offset < len(data):
    length = data[offset]
    if length < 2 or offset + length > len(data):
        raise ValueError(f'Invalid descriptor at {offset}')
    d = data[offset:offset + length]
    descriptor_type = d[1]
    if descriptor_type == 4:
        if length < 9:
            raise ValueError('Short interface descriptor')
        interface = {'Number': d[2], 'Alternate': d[3], 'Class': d[5], 'SubClass': d[6], 'Protocol': d[7]}
        result['Interfaces'].append(interface)
        encoding = None
    elif descriptor_type == 0x24 and interface and interface['Class'] == 0x0E:
        subtype = d[2]
        if interface['SubClass'] == 1:
            if subtype == 2 and length >= 15:
                count = d[14]
                if length < 15 + count:
                    raise ValueError('Short camera terminal bitmap')
                result['ControlBitmaps']['CameraTerminal'] = d[15:15 + count].hex(' ')
            elif subtype == 5 and length >= 8:
                count = d[7]
                if length < 8 + count:
                    raise ValueError('Short processing unit bitmap')
                result['ControlBitmaps']['ProcessingUnit'] = d[8:8 + count].hex(' ')
        elif interface['SubClass'] == 2:
            if subtype == 6:
                encoding = 'MJPEG'
            elif subtype == 0x10:
                encoding = d[5:9].decode('ascii', errors='replace')
            elif subtype in (7, 0x11):
                if length < 26:
                    raise ValueError('Short frame descriptor')
                width, height = struct.unpack_from('<HH', d, 5)
                # Frame-based and MJPEG descriptors place intervals at different offsets.
                default_offset, count_offset = (17, 21) if subtype == 0x11 else (21, 25)
                default = struct.unpack_from('<I', d, default_offset)[0]
                count = d[count_offset]
                if count:
                    if length < 26 + 4 * count:
                        raise ValueError('Incomplete frame interval list')
                    intervals = list(struct.unpack_from('<' + 'I' * count, d, 26))
                else:
                    if length < 38:
                        raise ValueError('Incomplete continuous frame interval range')
                    intervals = list(struct.unpack_from('<III', d, 26))
                result['Formats'].append({
                    'Encoding': encoding, 'Width': width, 'Height': height,
                    'DefaultFrameInterval': default, 'DefaultFps': 10_000_000 / default if default else None,
                    'DiscreteIntervals': intervals if count else None,
                    'ContinuousIntervalRange': intervals if not count else None,
                    'SupportedFps': [10_000_000 / value for value in intervals] if count else None,
                })
    offset += length

result['UsbAudioInterfacePresent'] = any(i['Class'] == 1 for i in result['Interfaces'])
(ROOT / 'cm400-usb-decoded.json').write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')
print(json.dumps(result, ensure_ascii=False, indent=2))
