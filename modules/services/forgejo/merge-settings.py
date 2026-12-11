"""Apply managed Forgejo settings while retaining generated keys."""
import configparser
import io
import sys
from pathlib import Path


def load(path):
    ini = configparser.ConfigParser(interpolation=None, allow_unnamed_section=True)
    ini.optionxform = str
    if path.exists():
        ini.read_string(path.read_text())
    return ini


settings, target = map(Path, sys.argv[1:])
config = load(target)
managed = load(settings)

for section in managed.sections():
    if not config.has_section(section):
        config.add_section(section)
    for name, value in managed[section].items():
        config[section][name] = value

output = io.StringIO()
config.write(output)
temporary = target.with_suffix(".ini.tmp")
temporary.write_text(output.getvalue())
temporary.replace(target)
