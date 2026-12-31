"""Exercise the actual zsh integration on a disposable PTY and dotfiles."""
import os, pathlib, pty, re, select, shlex, signal, tempfile, time, uuid

script = pathlib.Path(__file__).resolve().parents[1] / "Resources/Integration.zsh"
with tempfile.TemporaryDirectory() as folder:
    os.mkfifo(folder + "/input", 0o600)
    saved = pathlib.Path(folder, "saved")
    saved.write_text(
        "ffmpeg -i retained.mov -crf 23 retained.mp4\n"
        + "".join(f"echo previous-{n:05d} {'x' * 60}\n" for n in range(1300))
    )
    pathlib.Path(folder, ".zshrc").write_text(
        f'_nt_dir="{folder}"\n_nt_token=test\n_nt_style=1\n'
        'HISTFILE="$HOME/saved"\nHISTSIZE=12\nSAVEHIST=0\n'
        'setopt hist_ignore_space\nHISTORY_IGNORE="echo private-pattern*"\n'
        'zshaddhistory() { [[ "$1" != "echo private-hook"* ]]; }\n'
        f'source "{script}"\n')
    pid, fd = pty.fork()
    if not pid:
        os.chdir(folder)
        os.execve("/bin/zsh", ["zsh", "-i"], dict(TERM="xterm-256color", HOME=folder,
                  ZDOTDIR=folder, PATH="/usr/bin:/bin:/usr/sbin:/sbin", LANG="en_US.UTF-8"))
    def collect(maximum=1, idle=0.12):
        end = time.monotonic()+maximum
        data = b''
        while time.monotonic() < end and select.select([fd],[],[],idle if data else max(0,end-time.monotonic()))[0]:
            chunk = os.read(fd,65536)
            if not chunk:
                break
            data += chunk
        return data
    def ready(data):
        result = re.findall(rb'6973;test:(\d+):ready:([0-9a-f]+)\x07',data)
        assert result, repr(data)
        epoch, path = result[-1]
        return epoch, os.fsdecode(bytes.fromhex(path.decode()))
    def command(data, status, interrupted=False):
        started = re.findall(rb'6974;test:(\d+):start\x07', data)
        finished = re.findall(rb'6974;test:(\d+):finish:([0-9.]+):(\d+):([01])\x07', data)
        assert len(started) == len(finished) == 1, repr(data)
        sequence, duration, actual_status, actual_interrupted = finished[0]
        assert started[0] == sequence and int(actual_status) == status, repr(data)
        assert bool(int(actual_interrupted)) == interrupted, repr(data)
        return float(duration)
    try:
        first, path = ready(collect(3))
        assert os.path.samefile(path, folder), path
        pipe = os.open(folder+'/input', os.O_WRONLY|os.O_NONBLOCK)
        def send(num,action, trigger=True):
            os.write(pipe,num+b':'+action+b'\n')
            if trigger:
                os.write(fd,b'\x1b[6973~')
            return collect()
        inserted=send(first,b'insert:echo insert > check')
        assert b'accepted' in inserted and not os.path.exists(folder+'/check'),inserted
        assert b'6974;' not in inserted, inserted
        os.write(fd,b'\x15')
        second, _ = ready(collect())
        rejected=send(first,b'run:echo stale > check')
        third, _ = ready(rejected)
        assert b'rejected' in rejected and not os.path.exists(folder+'/check')
        result=send(third,b'run:echo once >> check')
        fourth, _ = ready(result)
        command(result, 0)
        assert pathlib.Path(folder,'check').read_text()=='once\n',result
        os.write(fd,b'cat\r')
        started = collect()
        assert b'busy' in started and b':start\x07' in started, started
        assert not send(fourth,b'run:echo bad >> check',False)
        os.write(fd,b'\x03')
        result=collect()
        ready(result)
        command(started + result, 130, interrupted=True)
        assert pathlib.Path(folder,'check').read_text()=='once\n',result

        os.write(fd, b'sleep 0.15; false\r')
        assert command(collect(idle=0.4), 1) >= 0.14
        os.write(fd, b'echo status:$?\r')
        result = collect()
        command(result, 0)
        assert b'\x07status:1\r\n' in result, result

        os.write(fd, b'sleep 0.5\r')
        started = collect()
        os.write(fd, b'\x1a')
        command(started + collect(), 128 + signal.SIGTSTP, interrupted=True)
        os.write(fd, b'fg\r')
        command(collect(idle=0.8), 0)

        special = pathlib.Path(folder, "spaces : é 猫\x07\x1b")
        special.mkdir()
        command = f"cd {shlex.quote(folder)}/$'spaces : é 猫\\a\\e'"
        os.write(fd, os.fsencode(command) + b'\r')
        _, path = ready(collect())
        assert os.path.samefile(path, special), repr(path)

        def history(epoch):
            request = str(uuid.uuid4()).upper()
            fifo = pathlib.Path(folder, f"history-{request}")
            os.mkfifo(fifo, 0o600)
            output = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
            received = bytearray()
            try:
                os.write(pipe, epoch + b':history:' + request.encode() + b'\n')
                os.write(fd, b'\x1b[6973~')
                deadline = time.monotonic() + 5
                while not received.endswith(b'\0\0') and time.monotonic() < deadline:
                    if select.select([output], [], [], 0.1)[0]:
                        received.extend(os.read(output, 16384))
                assert received.endswith(b'\0\0'), (len(received), collect())
                assert not collect(0.15), 'History unexpectedly appeared in the terminal'
                return bytes(received).split(b'\0')
            finally:
                os.close(output)
                fifo.unlink()

        for entry in (b'echo current-session', b' echo private-space', b'echo private-pattern', b'echo private-hook'):
            os.write(fd, entry + b'\r')
            prompt, _ = ready(collect())
        history_entries = history(prompt)
        assert b'echo current-session' in history_entries
        assert b'ffmpeg -i retained.mov -crf 23 retained.mp4' in history_entries
        assert len(history_entries) >= 1302, len(history_entries)
        assert not any(b'private-' in line for line in history_entries), 'Excluded history was returned'
        assert not list(pathlib.Path(folder).glob('history-copy-*')), 'Temporary history copy remained'
        print('PASS: proposals, exact prompt path, status, duration, interruption and suspension')
        print('PASS: history reads saved and current entries privately and preserves exclusions')
    finally:
        os.close(fd)
        os.waitpid(pid,0)
