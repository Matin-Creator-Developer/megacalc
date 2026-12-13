import os
path = 'lib/main.dart'
if os.path.exists(path):
    with open(path, 'r', encoding='utf-8') as f:
        lines = f.readlines()
    for i, line in enumerate(lines):
        if 'MegaCalc' in line:
            start = max(0, i - 20)
            end = min(len(lines), i + 20)
            for j in range(start, end):
                print(f"{j+1}: {lines[j].rstrip()}")
            break
else:
    print("File not found.")
