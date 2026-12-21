import os

def process_file(filepath):
    if not os.path.isfile(filepath): return
    with open(filepath, 'r') as f:
        content = f.read()

    # Protect the github repo
    content = content.replace('SwordFM_Android', 'SWORDFM_RESERVED_REPO')
    
    # Replace "SwordFM" with "SwordForge"
    content = content.replace('SwordFM', 'SwordForge')
    
    # Also replace "swordfm" with "swordforge" where appropriate?
    # No, the user just said "name the application SwordForge", meaning display name.
    # lowercase `swordfm` might be used in package names, shared prefs keys, etc. 
    # Let's keep `swordfm` unchanged to avoid breaking settings and packages.
    
    # Restore github repo
    content = content.replace('SWORDFM_RESERVED_REPO', 'SwordFM_Android')

    with open(filepath, 'w') as f:
        f.write(content)

for root, dirs, files in os.walk('lib'):
    for file in files:
        if file.endswith('.dart') or file.endswith('.arb'):
            process_file(os.path.join(root, file))

# Also do it for android files where it matters? 
# The AndroidManifest.xml was already modified via sed.
