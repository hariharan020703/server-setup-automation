import getpass
import os

DEFAULT_APP_NAME = "unknown-app"
DEFAULT_APP_ENV = "development"
DEFAULT_APP_PORT = "8000"


def read_setting(name: str, default_value: str) -> str:
    """Return an environment variable, or the default value if it is missing."""
    value = os.getenv(name)
    if value is None or value == "":
        print(f"WARNING: {name} is not set. Using default: {default_value}")
        return default_value
    return value


def main() -> None:
    """Show the application configuration and a simple health message."""
    app_name = read_setting("APP_NAME", DEFAULT_APP_NAME)
    app_env = read_setting("APP_ENV", DEFAULT_APP_ENV)
    app_port = read_setting("APP_PORT", DEFAULT_APP_PORT)

    print()
    print("APPLICATION CONFIGURATION")
    print(f"App Name    : {app_name}")
    print(f"Environment : {app_env}")
    print(f"Port        : {app_port}")
    print(f"Running As  : {getpass.getuser()}")
    print()

    if app_port.isdigit():
        print(f"HEALTH: OK - {app_name} is ready on port {app_port}")
    else:
        print(f"HEALTH: ERROR - APP_PORT must be a number, but it is '{app_port}'")


if __name__ == "__main__":
    main()
