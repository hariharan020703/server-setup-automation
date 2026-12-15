# Server Setup & Health Check Automation

A beginner-friendly Bash project that prepares a Linux server for a small application called **ticket-api**.

One script, `scripts/setup.sh`, does everything:

1. Creates a service user called `appuser`.
2. Creates the application, log and config directories.
3. Sets safe ownership and permissions.
4. Creates an environment file, `config/app.env`.
5. Stores the application settings (`APP_NAME`, `APP_ENV`, `APP_PORT`) in that file.
6. Runs a health check.
7. Records every step, with a timestamp, in `output/execution.log`.

The script is **safe to run many times**. A second run never creates a duplicate user and never fails just because something already exists.

Tested on: **Ubuntu 24.04.5 LTS** (clean install). It works the same way on Ubuntu 22.04 and Debian 12.

---

## 1. Project Overview

| Part | Purpose |
|------|---------|
| `scripts/setup.sh` | The automation script. Run it with `sudo`. |
| `scripts/setup.sh --check` | Runs **only** the health check. It changes nothing, which makes it useful for testing. |
| `app/app.py` | A tiny Python app. It reads its settings from environment variables and prints them. |
| `config/app.env` | The settings file. The script creates it on the first run. |
| `output/execution.log` | The history of every run, with timestamps. |

---

## 2. Folder Structure

```text
server-setup-automation/
│
├── scripts/
│   └── setup.sh          the setup and health check script
│
├── app/
│   └── app.py            the Python application
│
├── config/
│   └── app.env           created by setup.sh (APP_NAME, APP_ENV, APP_PORT)
│
├── logs/                 empty folder for the application's own logs
│
├── output/
│   └── execution.log     created by setup.sh (one line per step)
│
├── README.md
└── .gitignore            keeps generated files out of Git
```

`config/app.env` and `output/execution.log` do not exist until you run the script for the first time.

---

## 3. Linux Concepts Used

### root and sudo
`root` is the administrator account, and it can do anything. Creating users and changing file owners needs root. `sudo` runs **one command** as root, so the script must be started with `sudo`.

### Users and service users
Every program on Linux runs **as some user**, and it can only do what that user is allowed to do.

A **service user** (also called a system user) is an account made only for running one program:

- No password and no login shell, so nobody can log in as it.
- No home folder.
- Not in the `sudo` group, so it has **no admin rights**.

If the app is ever hacked, the attacker only gets `appuser`'s small rights, not root's.

### Groups
A group is a named set of users. `useradd --user-group` creates a group called `appuser` that has the same name as the user.

### Ownership
Every file and folder has an **owner** (a user) and a **group**. You can see both in `ls -l`:

```
drwxr-x--- 2 appuser appuser 4096 Dec 15 10:19 app
              owner   group
```

### Permissions (rwx and numbers)
Each file has three sets of permissions: for the **owner**, for the **group** and for **everyone else** ("others").

| Letter | Number | On a file | On a folder |
|--------|--------|-----------|-------------|
| `r` | 4 | read the content | list the names inside |
| `w` | 2 | change the content | create, delete or rename files inside |
| `x` | 1 | run it as a program | **enter** the folder (`cd`, open files inside) |

Add the numbers for each set: `rwx = 4+2+1 = 7`, `r-x = 4+1 = 5`, `rw- = 4+2 = 6`, `r-- = 4`, `--- = 0`.

**750 on `app/` and `logs/`** (`drwxr-x---`):

| Who | Number | Meaning |
|-----|--------|---------|
| owner `appuser` | 7 = rwx | full control: list, create, delete, enter |
| group `appuser` | 5 = r-x | can list and enter, but **cannot** create or delete |
| others | 0 = --- | nothing at all |

**640 on `config/app.env`** (`-rw-r-----`):

| Who | Number | Meaning |
|-----|--------|---------|
| owner `root` | 6 = rw- | the admin can read and edit the settings |
| group `appuser` | 4 = r-- | the app can **read** its settings, but cannot change them |
| others | 0 = --- | nothing at all |

**Why never `chmod 777`?** 777 means *everyone* on the machine can read, change and delete the file. Any user or any hacked program could rewrite your configuration. Always give the **smallest** permissions that work.

### Shell variables vs exported environment variables

```bash
APP_NAME="ticket-api"      # a shell variable: only THIS shell can see it
export APP_NAME            # now it is an environment variable
python3 app/app.py         # programs started from this shell can see it
```

- A **shell variable** lives only inside the current shell. Programs you start from it, like `python3`, **cannot** see it.
- An **exported environment variable** is copied to every program started from that shell.
- `source config/app.env` runs the lines of the file in the current shell, so you get **shell variables** only.
- `set -a` means "export every variable I create from now on". `set +a` turns that off again.

Inside `setup.sh`, `APP_NAME`, `APP_ENV` and `APP_PORT` are plain shell variables. The script only uses them to write the env file. They are never exported.

### Idempotency
A script is **idempotent** when running it twice gives the same result as running it once. This script checks before it acts: "does the user exist?", "does the env file exist?". It uses commands that are safe to repeat, such as `mkdir -p`, `chown` and `chmod`.

### Exit codes
Every command finishes with a number. `0` means success and anything else means failure. See it with `echo $?`. The script exits with `0` when everything is fine and `1` when something failed.

### Standard output, errors and `/dev/null`
`> /dev/null 2>&1` throws away a command's normal output **and** its error output. We use it when we only care whether a command succeeded, not what it printed.

---

## 4. How `setup.sh` Works, Section by Section

### Step 1: Initialize

```bash
#!/bin/bash
set -Eeuo pipefail
```

- `#!/bin/bash` is the **shebang**. It tells Linux to run this file with Bash.
- `set -e` stops the script as soon as a command fails.
- `set -u` stops the script if it uses a variable that was never set (this catches typos).
- `set -o pipefail` makes a pipeline like `a | b` fail if **any** part fails, not just the last one.
- `set -E` makes the error trap (see below) work inside functions too.

Next come the reusable variables: `APP_NAME`, `APP_ENV`, `APP_PORT`, `SERVICE_USER`, the modes `750` and `640`, and all the paths.

```bash
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
```
`$0` is the path of the script, for example `./scripts/setup.sh`. `dirname` gives its folder, `scripts`, and `/..` goes one level up. `cd ... && pwd` turns that into a full path, such as `/opt/server-setup-automation`. Because of this, the script finds the project folder no matter where you run it from.

Then the script:
1. Reads its argument. With no argument it runs the full setup. With `--check` it runs only the health check. Anything else prints the usage and exits with `1`.
2. Prints the starting banner.
3. `check_root` checks that `$EUID` (a built-in Bash variable holding the current user's ID) is `0`, the ID of root. If it isn't, the script stops with "must be run as root".
4. `check_required_commands` uses `command -v` to check that every tool the script needs is installed, **before** using any of them.
5. `prepare_log_file` creates the `output/` folder so logging can start.
6. `trap '...' ERR` says: if any command fails unexpectedly, write "Unexpected error on line N" to the log before stopping. No failure is silent.

### Step 2: Create the service user

```bash
if id "$SERVICE_USER" > /dev/null 2>&1; then
    ... already exists, nothing to do
else
    useradd --system --user-group --no-create-home --shell /usr/sbin/nologin "$SERVICE_USER"
fi
```

`id appuser` succeeds only if the user exists. That check is what stops duplicate users.

### Step 3: Create directories

`mkdir -p` creates `app/`, `logs/` and `config/`. The `-p` means "no error if it already exists".

### Step 4: Configure permissions

`chown -R appuser:appuser` makes `appuser` the owner of `app/` and `logs/`, including the files inside. `chmod 750` sets the permissions explained above. Both commands run on **every** run, so wrong permissions get repaired automatically.

### Step 5: Environment file

If `config/app.env` does **not** exist, the script creates it with:

```bash
APP_NAME="ticket-api"
APP_ENV="development"
APP_PORT="8000"
```

If the file **already exists**, the script keeps it and does not overwrite your changes. Either way, it then sets `root:appuser` ownership and `640` permissions.

Never put real passwords, API keys or tokens in this file. It is also listed in `.gitignore` so it is never committed to Git.

### Step 6: Health check

The health check verifies:

| Check | How |
|-------|-----|
| The service user exists | `id appuser` |
| The app directory exists, with 750 and `appuser:appuser` | `[ -d ... ]` and `stat` |
| `appuser` can actually open the app directory | `runuser -u appuser -- test -x app` |
| The log directory exists, with 750 and `appuser:appuser` | `[ -d ... ]` and `stat` |
| The env file exists, with 640 and `root:appuser` | `[ -f ... ]` and `stat` |
| `APP_NAME`, `APP_ENV` and `APP_PORT` are present and not empty | `grep -Eq` |

Every check prints `PASS` or `FAIL`. At the end you get either `HEALTH CHECK PASSED` or `HEALTH CHECK FAILED: N problem(s) found`. On failure the script exits with code `1`.

### Step 7: Logging

Every message goes through the `log` function:

```bash
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $message" | tee -a "$EXECUTION_LOG"
```

It prints the line on the screen **and** appends it to `output/execution.log`. The levels are `INFO`, `PASS`, `FAIL` and `ERROR`. The script never logs the contents of the env file.

---

## 5. Important Commands Explained

| Command | What it does | Used for |
|---------|--------------|----------|
| `set -Eeuo pipefail` | Makes the script stop on errors instead of continuing | Safety |
| `$( ... )` | Runs a command and puts its output in place | Timestamps, paths, `stat` results |
| `dirname "$0"` | Returns the folder that contains the script | Finding the project folder |
| `$EUID` | The ID of the user running the script (root = 0) | Root check |
| `command -v NAME` | Succeeds if the command `NAME` is installed | Checking required commands |
| `id appuser` | Shows a user's ID and groups, and fails if the user doesn't exist | User exists? |
| `useradd --system` | Creates a system (service) account | Creating `appuser` |
| `--user-group` | Also creates a group with the same name | Group `appuser` |
| `--no-create-home` | Doesn't make a `/home/appuser` folder | Service users don't need one |
| `--shell /usr/sbin/nologin` | Blocks logins: the "shell" just says "not available" | Nobody can log in as `appuser` |
| `mkdir -p DIR` | Creates a folder, with no error if it exists | Creating directories |
| `chown -R USER:GROUP PATH` | Changes the owner and group, `-R` = including everything inside | Ownership |
| `chmod 750 PATH` | Sets the permissions | Permissions |
| `cat > FILE <<EOF ... EOF` | Writes the lines between `<<EOF` and `EOF` into FILE (a "here document") | Creating `app.env` |
| `stat -c '%a' PATH` | Prints the permission number, for example `750` | Health check |
| `stat -c '%U:%G' PATH` | Prints the owner and group, for example `appuser:appuser` | Health check |
| `[ -d PATH ]` / `[ -f PATH ]` | True if PATH is a folder or a file | Health check |
| `runuser -u appuser -- test -x DIR` | Runs `test -x DIR` **as appuser** to check whether appuser can enter DIR | Health check |
| `grep -Eq "^APP_PORT=\"?[^\"]+" FILE` | Quietly checks for a line that starts with `APP_PORT=` followed by a real value | Env variable check |
| `date '+%Y-%m-%d %H:%M:%S'` | Prints the time, for example `2026-12-15 10:19:44` | Log timestamps |
| `tee -a FILE` | Shows text on the screen **and** appends it to FILE | Logging |
| `cmd \|\| fail "msg"` | `\|\|` = "if the left side fails, run the right side" | Clear error messages |
| `trap '...' ERR` | Runs code whenever a command fails unexpectedly | No silent failures |
| `$((A + 1))` | Arithmetic in Bash | Counting failed checks |
| `exit 0` / `exit 1` | Ends the script with success or failure | Exit codes |

---

## 6. Setup Prerequisites

- An **Ubuntu 22.04 / 24.04** or **Debian 12** virtual machine.
- A user account that can use `sudo`. Check with `sudo whoami`, which should print `root`.
- Python 3. Check with `python3 --version`. If it's missing, run `sudo apt update && sudo apt install -y python3`.
- The project copied onto the **VM's own disk**. Do not run it from a VirtualBox/VMware *shared folder*, because `chown` and `chmod` don't work there.

### Put the project in `/opt` (important)

On modern Ubuntu and Debian your home folder is private (`drwxr-x---` or `drwx------`). `appuser` is "others" for your home folder, so it **cannot enter it**, and therefore cannot reach `app/` inside it. `/opt` is the standard place for extra applications, and everyone can enter it.

```bash
sudo mkdir -p /opt/server-setup-automation
sudo chown "$USER":"$USER" /opt/server-setup-automation
cp -r ~/server-setup-automation/. /opt/server-setup-automation/
cd /opt/server-setup-automation
```

If you forget this step, the health check tells you: `appuser cannot open .../app`.

---

## 7. How to Execute the Script

```bash
cd /opt/server-setup-automation
chmod +x scripts/setup.sh          # allow the file to be run as a program
sudo ./scripts/setup.sh            # full setup + health check
echo $?                            # 0 = success, 1 = failure
sudo ./scripts/setup.sh --check    # health check only, changes nothing
```

---

## 8. How to Verify Users and Permissions

```bash
whoami
```
Shows **your** user, for example `learner`. This is the account you are typing as.

```bash
id appuser
```
```
uid=999(appuser) gid=999(appuser) groups=999(appuser)
```
A number below 1000 means a system user (your number may be different). It is only in its own group, with no `sudo` group.

```bash
getent passwd appuser
```
```
appuser:x:999:999::/home/appuser:/usr/sbin/nologin
```
The last field is `/usr/sbin/nologin`, so nobody can log in as `appuser`. (The home folder is listed, but it was never created.)

```bash
sudo -l -U appuser
```
```
User appuser is not allowed to run sudo on <your-vm-name>.
```
This proves `appuser` has **no admin rights**.

```bash
ls -ld app logs
```
```
drwxr-x--- 2 appuser appuser 4096 Dec 15 10:19 app
drwxr-x--- 2 appuser appuser 4096 Dec 15 10:19 logs
```
`-d` shows the folder itself, not what's inside it.

```bash
ls -l config/app.env
```
```
-rw-r----- 1 root appuser 60 Dec 15 10:19 config/app.env
```

```bash
ls app
```
```
ls: cannot open directory 'app': Permission denied
```
**This is correct.** You are "others" for `app/`, and others have `0` permissions. Use `sudo ls -l app` to look inside.

```bash
stat -c '%a %U:%G %n' app logs config/app.env
```
```
750 appuser:appuser app
750 appuser:appuser logs
640 root:appuser config/app.env
```

---

## 9. How to Inspect the Execution Log

```bash
cat output/execution.log                 # the whole log
tail -n 20 output/execution.log          # the last 20 lines
grep -E "FAIL|ERROR" output/execution.log # only the problems
```

Each line has the format:
```
[date time] [LEVEL] message
```

The log file is owned by root with mode `644`, so you can read it without `sudo`, but only root can write to it. New runs are **appended**, so older runs stay in the file.

---

## 10. How to Run the Python Application

Run the app **as appuser**, with the settings from `config/app.env`:

```bash
cd /opt/server-setup-automation
sudo -u appuser bash -c 'set -a; source config/app.env; set +a; python3 app/app.py'
```

| Part | Meaning |
|------|---------|
| `sudo -u appuser` | Run the next command as `appuser` instead of root |
| `bash -c '...'` | Start a small Bash shell that runs the commands inside the quotes |
| `set -a` | Export every variable created from now on |
| `source config/app.env` | Load `APP_NAME`, `APP_ENV` and `APP_PORT` from the file |
| `set +a` | Stop auto-exporting |
| `python3 app/app.py` | Start the app, which can now see the three variables |

### See the shell-vs-export difference yourself

```bash
sudo -u appuser bash -c 'source config/app.env; echo "Shell sees: $APP_NAME"; python3 app/app.py'
```
```
Shell sees: ticket-api
WARNING: APP_NAME is not set. Using default: unknown-app
WARNING: APP_ENV is not set. Using default: development
WARNING: APP_PORT is not set. Using default: 8000
...
```
The **shell** can see `APP_NAME`, but **Python** cannot, because the variables were not exported. So the app falls back to its default values.

### How `app.py` works

- `os.getenv("APP_NAME")` reads an environment variable. It returns `None` if the variable is missing.
- `read_setting()` returns the value, or prints a `WARNING` and returns the default value if the variable is missing or empty.
- `getpass.getuser()` shows which user the app is running as.
- The health message is `OK` when `APP_PORT` is a number. Otherwise it shows an `ERROR`.

---

## 11. Expected Output

### First run

```
==================================================
 Server Setup & Health Check: ticket-api
==================================================
[2026-12-15 10:19:44] [INFO] ========== Setup started: ticket-api (development, port 8000) ==========
[2026-12-15 10:19:44] [INFO] Step 1: Running as root and all required commands are available
[2026-12-15 10:19:44] [INFO] Step 2: Creating service user 'appuser'
[2026-12-15 10:19:44] [INFO] Created system user 'appuser' (no home folder, no login shell, no sudo rights)
[2026-12-15 10:19:44] [INFO] Step 3: Creating application, log and config directories
[2026-12-15 10:19:44] [INFO] Directory ready: /opt/server-setup-automation/app
[2026-12-15 10:19:44] [INFO] Directory ready: /opt/server-setup-automation/logs
[2026-12-15 10:19:44] [INFO] Directory ready: /opt/server-setup-automation/config
[2026-12-15 10:19:44] [INFO] Step 4: Setting ownership and permissions
[2026-12-15 10:19:44] [INFO] /opt/server-setup-automation/app -> owner appuser:appuser, mode 750
[2026-12-15 10:19:44] [INFO] /opt/server-setup-automation/logs -> owner appuser:appuser, mode 750
[2026-12-15 10:19:44] [INFO] Step 5: Configuring environment file
[2026-12-15 10:19:44] [INFO] Created environment file: /opt/server-setup-automation/config/app.env
[2026-12-15 10:19:44] [INFO] /opt/server-setup-automation/config/app.env -> owner root:appuser, mode 640
[2026-12-15 10:19:44] [INFO] Step 6: Running health check
[2026-12-15 10:19:44] [PASS] Service user exists: appuser
[2026-12-15 10:19:44] [PASS] Application directory exists: /opt/server-setup-automation/app
[2026-12-15 10:19:44] [PASS] /opt/server-setup-automation/app has mode 750 and owner appuser:appuser
[2026-12-15 10:19:44] [PASS] appuser can open the application directory
[2026-12-15 10:19:44] [PASS] Log directory exists: /opt/server-setup-automation/logs
[2026-12-15 10:19:44] [PASS] /opt/server-setup-automation/logs has mode 750 and owner appuser:appuser
[2026-12-15 10:19:44] [PASS] Environment file exists: /opt/server-setup-automation/config/app.env
[2026-12-15 10:19:44] [PASS] /opt/server-setup-automation/config/app.env has mode 640 and owner root:appuser
[2026-12-15 10:19:44] [PASS] Environment variable is set: APP_NAME
[2026-12-15 10:19:44] [PASS] Environment variable is set: APP_ENV
[2026-12-15 10:19:44] [PASS] Environment variable is set: APP_PORT
[2026-12-15 10:19:44] [INFO] HEALTH CHECK PASSED: all checks are OK
[2026-12-15 10:19:44] [INFO] ========== Setup finished successfully ==========
```

### Second run (only the differences)

```
[INFO] User 'appuser' already exists. Nothing to do.
[INFO] Environment file already exists. Keeping its current values: /opt/server-setup-automation/config/app.env
[INFO] HEALTH CHECK PASSED: all checks are OK
```

### Python app

```
APPLICATION CONFIGURATION
App Name    : ticket-api
Environment : development
Port        : 8000
Running As  : appuser

HEALTH: OK - ticket-api is ready on port 8000
```

### Running without sudo

```
ERROR: This script must be run as root. Try: sudo ./scripts/setup.sh
```

---

## 12. Testing Guide

Run all tests from `/opt/server-setup-automation`. The tests use `mv` instead of `rm`, so nothing is lost and you can always move files back. After each `sudo ./scripts/setup.sh ...` command, run `echo $?` to see the exit code.

### Test 1: First execution on a clean VM
```bash
sudo ./scripts/setup.sh
echo $?
```
**Expected:** "Created system user 'appuser'", every check `PASS`, `HEALTH CHECK PASSED`, exit code `0`.
**Verify:** `id appuser`, `ls -ld app logs`, `ls -l config/app.env` (see section 8).

### Test 2: Second execution
```bash
sudo ./scripts/setup.sh
echo $?
grep -c '^appuser:' /etc/passwd
```
**Expected:** "already exists. Nothing to do.", "Keeping its current values", `HEALTH CHECK PASSED`, exit code `0`. The `grep -c` prints `1`, so there is exactly one `appuser` and no duplicate.

### Test 3: Missing application directory
```bash
sudo mv app /tmp/app.backup
sudo ./scripts/setup.sh --check
echo $?
sudo mv /tmp/app.backup app
sudo ./scripts/setup.sh --check
```
**Expected:** `[FAIL] Application directory is missing`, `HEALTH CHECK FAILED: 1 problem(s) found`, exit code `1`. After moving it back, the check passes.
(If you run the full setup instead of `--check`, `mkdir -p` recreates an **empty** `app/` folder, but `app.py` would still be in the backup.)

### Test 4: Missing environment file
```bash
sudo mv config/app.env /tmp/app.env.backup
sudo ./scripts/setup.sh --check
echo $?
sudo ./scripts/setup.sh
```
**Expected:** `--check` shows `[FAIL] Environment file is missing` and exits with `1`. The full setup then shows "Created environment file" and `HEALTH CHECK PASSED`, because the script repaired it.

### Test 5: Incorrect permissions
```bash
sudo chmod 755 logs
sudo chmod 644 config/app.env
sudo chown root:root app
sudo ./scripts/setup.sh --check
sudo ./scripts/setup.sh
ls -ld app logs
ls -l config/app.env
```
**Expected:** `--check` shows 4 `FAIL` lines, for example `logs has mode 755 ... (expected 750 and appuser:appuser)`. The full setup fixes all of them and the health check passes.

### Test 6: Missing required environment variable
```bash
sudo sed -i '/^APP_PORT=/d' config/app.env
sudo cat config/app.env
sudo ./scripts/setup.sh
echo $?
```
`sed -i '/^APP_PORT=/d'` deletes the line that starts with `APP_PORT=`. You can also use `sudo nano config/app.env` and delete the line yourself.

**Expected:** "Keeping its current values", `[FAIL] Environment variable is missing or empty: APP_PORT`, exit code `1`. The script does **not** overwrite your file. It tells you what is wrong.

See how the app reacts:
```bash
sudo -u appuser bash -c 'set -a; source config/app.env; set +a; python3 app/app.py'
```
**Expected:** `WARNING: APP_PORT is not set. Using default: 8000`.

Fix it and test again:
```bash
echo 'APP_PORT="8000"' | sudo tee -a config/app.env
sudo ./scripts/setup.sh
```
**Expected:** `HEALTH CHECK PASSED`.

### Test 7 (extra): Not running as root
```bash
./scripts/setup.sh
echo $?
```
**Expected:** `ERROR: This script must be run as root.`, exit code `1`.

### Reset everything for a fresh "first run" test (optional)
These commands are **not** part of the script. Run them only on your practice VM.
```bash
sudo chown -R "$USER":"$USER" app logs
sudo mv config/app.env /tmp/app.env.old
sudo userdel appuser
```

---

## 13. Troubleshooting

| Problem | Cause | Fix |
|---------|-------|-----|
| `$'\r': command not found` | The file has Windows line endings | `sed -i 's/\r$//' scripts/setup.sh` |
| `Permission denied` when running `./scripts/setup.sh` | The file is not executable | `chmod +x scripts/setup.sh` |
| `must be run as root` | You forgot `sudo` | `sudo ./scripts/setup.sh` |
| `appuser cannot open .../app` | The project is inside your private home folder | Move it to `/opt` (section 6) |
| `chown: ... Operation not permitted` | The project is on a VM shared folder | Copy it onto the VM's own disk |
| `ls app` says Permission denied | This is expected: you are "others" | `sudo ls -l app` |
