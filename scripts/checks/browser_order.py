from pathlib import Path

root = Path("Sources")

# These sections would require live foreground input, an OS update or process termination to probe end to end.
# Exercise the check itself by removing the protected operation in memory on every run.
def ordered(file, start, operations):
    source = (root / file).read_text().split(start, 1)[1]
    body = source.split("\n    }", 1)[0]
    def valid(text):
        for operation in operations:
            before, found, text = text.partition(operation)
            if not found:
                return False
        return True
    assert valid(body), (file, start, operations)
    for operation in operations:
        assert not valid(body.replace(operation, "")), (file, operation)
