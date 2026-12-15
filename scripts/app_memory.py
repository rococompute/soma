"""Guest RAM for running a compiled Soma application under Solo5."""
import os


def app_memory_arg():
    return "--mem=" + os.environ.get("SOMA_APP_MEMORY_MIB", "32")
