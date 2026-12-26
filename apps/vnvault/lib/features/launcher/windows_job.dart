import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win;

/// argv serialization for CreateProcessW. No shell is involved.
String windowsArgument(String value) {
  if (value.contains('\x00')) throw const FormatException('NUL in argument');
  final quoted = StringBuffer('"');
  var slashes = 0;
  for (final code in value.codeUnits) {
    if (code == 92) {
      slashes++;
      continue;
    }
    quoted.write('\\' * (code == 34 ? slashes * 2 + 1 : slashes));
    slashes = 0;
    quoted.writeCharCode(code);
  }
  quoted.write('\\' * (slashes * 2));
  quoted.write('"');
  return quoted.toString();
}

// JOBOBJECT_EXTENDED_LIMIT_INFORMATION from winnt.h. The win32 package
// exposes the system calls but omits this structure.
final class _Limits extends Struct {
  @Array(2)
  external Array<Int64> timeLimits;
  @Uint32()
  external int flags;
  @Array(2)
  external Array<UintPtr> workingSet;
  @Uint32()
  external int processLimit;
  @UintPtr()
  external int affinity;
  @Array(2)
  external Array<Uint32> priority;
  @Array(6)
  external Array<Uint64> ioCounters;
  @Array(4)
  external Array<UintPtr> memory;
}

final class _Accounting extends Struct {
  @Array(4)
  external Array<Int64> time;
  @Uint32()
  external int pageFaults;
  @Uint32()
  external int total;
  @Uint32()
  external int active;
  @Uint32()
  external int terminated;
}

/// Start suspended, assign to a kill-on-close Job Object, then resume.
/// Do not assume a bootstrap executable's exit means the game has exited.
final class WindowsJob {
  WindowsJob._(this._job, this._leader) {
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _poll());
  }
  final win.HANDLE _job;
  final win.HANDLE _leader;
  final _exit = Completer<int>();
  late final Timer _timer;
  Future<int> get exitCode => _exit.future;

  static WindowsJob start(
    String executable,
    String workingDirectory,
    List<String> args, {
    String? privateHome,
  }) {
    if (!Platform.isWindows) throw UnsupportedError('Windows only');
    return using((arena) {
      final job = win.CreateJobObject(null, null).value;
      if (job.address == 0) throw StateError('Could not create Windows job');
      try {
        final limits = arena<_Limits>();
        limits.ref.flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if (!win.SetInformationJobObject(
          job,
          win.JobObjectExtendedLimitInformation,
          limits,
          sizeOf<_Limits>(),
        ).value) {
          throw StateError('Unable to contain game processes');
        }
        final start = arena<win.STARTUPINFO>();
        start.ref.cb = sizeOf<win.STARTUPINFO>();
        final info = arena<win.PROCESS_INFORMATION>();
        final command = [executable, ...args].map(windowsArgument).join(' ');
        final drive = privateHome == null
            ? ''
            : p.rootPrefix(privateHome).replaceFirst(RegExp(r'[\\/]+$'), '');
        final overrides = <String, String>{
          if (privateHome != null) ...{
            'HOME': privateHome,
            'USERPROFILE': privateHome,
            'HOMEDRIVE': drive,
            'HOMEPATH': privateHome.substring(drive.length),
            'APPDATA': p.join(privateHome, 'AppData', 'Roaming'),
            'LOCALAPPDATA': p.join(privateHome, 'AppData', 'Local'),
            'TEMP': p.join(privateHome, 'Temp'),
            'TMP': p.join(privateHome, 'Temp'),
          },
        };
        final environment = <String>[
          for (final entry in overrides.entries) '${entry.key}=${entry.value}',
          for (final key in [
            'SystemRoot',
            'WINDIR',
            'PATH',
            'TEMP',
            'TMP',
            'USERPROFILE',
            'USERNAME',
            'HOMEDRIVE',
            'HOMEPATH',
            'LOCALAPPDATA',
            'APPDATA',
            'ProgramData',
            'ProgramFiles',
            'ProgramFiles(x86)',
            'CommonProgramFiles',
            'CommonProgramFiles(x86)',
            'ComSpec',
            'PUBLIC',
            'ALLUSERSPROFILE',
            'SystemDrive',
            'PROCESSOR_ARCHITECTURE',
            'NUMBER_OF_PROCESSORS',
          ])
            if (!overrides.containsKey(key))
              if (Platform.environment[key] case final String value)
                '$key=$value',
        ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final ok = win.CreateProcess(
          win.PCWSTR(executable.toNativeUtf16(allocator: arena)),
          win.PWSTR(command.toNativeUtf16(allocator: arena)),
          null,
          null,
          false,
          win.CREATE_SUSPENDED |
              win.CREATE_UNICODE_ENVIRONMENT |
              win.CREATE_NO_WINDOW,
          '${environment.join('\x00')}\x00'.toNativeUtf16(allocator: arena),
          win.PCWSTR(workingDirectory.toNativeUtf16(allocator: arena)),
          start,
          info,
        ).value;
        if (!ok) throw StateError('Windows could not start the game');
        final child = info.ref.hProcess;
        final thread = info.ref.hThread;
        try {
          if (!win.AssignProcessToJobObject(job, child).value ||
              win.ResumeThread(thread).value == 0xffffffff) {
            throw StateError('Windows could not track the game');
          }
          return WindowsJob._(job, child);
        } catch (_) {
          win.TerminateProcess(child, 1);
          win.CloseHandle(child);
          rethrow;
        } finally {
          win.CloseHandle(thread);
        }
      } catch (_) {
        win.CloseHandle(job);
        rethrow;
      }
    });
  }

  void _poll() {
    if (_exit.isCompleted) return;
    using((arena) {
      final stats = arena<_Accounting>();
      if (!win.QueryInformationJobObject(
        _job,
        win.JobObjectBasicAccountingInformation,
        stats,
        sizeOf<_Accounting>(),
        null,
      ).value) {
        _exit.completeError(StateError('Could not query Windows job'));
      } else if (stats.ref.active == 0) {
        // The active count can reach zero before Windows signals the process
        // object. Do not release its working directory until exit is final.
        final signal = win.WaitForSingleObject(_leader, 0).value;
        if (signal == win.WAIT_TIMEOUT) return;
        if (signal != win.WAIT_OBJECT_0) {
          _exit.completeError(StateError('Could not verify Windows exit'));
        } else {
          final code = arena<Uint32>();
          final success = win.GetExitCodeProcess(_leader, code).value;
          _exit.complete(success ? code.value : -1);
        }
      }
      if (_exit.isCompleted) {
        _timer.cancel();
        win.CloseHandle(_leader);
        win.CloseHandle(_job);
      }
    });
  }

  Future<void> stop() async {
    if (_exit.isCompleted) {
      await exitCode;
      return;
    }
    if (!win.TerminateJobObject(_job, 1).value) {
      throw StateError('Windows could not terminate the game');
    }
    await exitCode.timeout(const Duration(seconds: 5));
  }
}
