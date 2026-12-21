import re

with open("lib/screens/tools_screen.dart", "r") as f:
    text = f.read()

# Fix the broken withValues formatting
text = re.sub(r"withValues\(alpha:\s*\(\s*([0-9\.]+),\s*\),\s*\)", r"withValues(alpha: \1)", text)
text = re.sub(r"withValues\(alpha:\s*\(\s*([0-9\.]+)\s*\)\s*\)", r"withValues(alpha: \1)", text)
text = re.sub(r"withValues\(alpha:\s*([0-9\.]+)\s*\)", r"withValues(alpha: \1)", text)

with open("lib/screens/tools_screen.dart", "w") as f:
    f.write(text)
