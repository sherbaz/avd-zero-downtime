"""State shared by the fake az and terraform commands. One JSON file stands in for Azure."""
import contextlib
import fcntl
import json
import os

PATH = os.environ["FAKE_STATE"]
GROUP = "/subscriptions/sub/resourceGroups/rg-tst-small-hosts"
POOL = "/subscriptions/sub/resourceGroups/rg-tst-small-core/providers/Microsoft.DesktopVirtualization/hostPools/hp-tst-small"


@contextlib.contextmanager
def state():
    with open(PATH + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with open(PATH) as f:
            data = json.load(f)
        yield data
        with open(PATH, "w") as f:
            json.dump(data, f, indent=1)


def vm_id(name):
    return f"{GROUP}/providers/Microsoft.Compute/virtualMachines/{name}"


def event(data, *what):
    data["events"].append(" ".join(what))
