"""Signing providers. Importing this package registers every provider module in it.

A provider is a module that calls `register_provider(...)` at import time; `load_all()` imports them all, so
adding a provider (a commercial certificate service, Apple Developer ID) is adding a file here -- nothing that
packages a release changes, because the release only talks to the SigningProvider interface and the policy
says which one to use (docs/security/certificate-migration.md)."""
import importlib
import pkgutil


def load_all() -> None:
    for module in pkgutil.iter_modules(__path__):
        importlib.import_module(f"{__name__}.{module.name}")
