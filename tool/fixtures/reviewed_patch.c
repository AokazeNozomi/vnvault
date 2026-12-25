// Disposable Win32 fixture. Its own dialog accepts a decision only after
// the test observes it on the container's private display.
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define GAME "C:\\VNVault\\"
#define TITLE "VNVault patch test fixture"

static int matches(const char *file, const char *expected) {
  FILE *stream = fopen(file, "rb");
  if (!stream) return 0;
  char bytes[64];
  size_t count = fread(bytes, 1, sizeof bytes, stream);
  fclose(stream);
  return count == strlen(expected) && !memcmp(bytes, expected, count);
}

static int write_text(const char *file, const char *text) {
  FILE *stream = fopen(file, "wb");
  if (!stream) return 0;
  int ok = fputs(text, stream) >= 0;
  return fclose(stream) == 0 && ok;
}

static DWORD WINAPI answer(void *unused) {
  (void)unused;
  for (int i = 0; i < 600; i++) {
    Sleep(50);
    HWND dialog = FindWindowA("#32770", TITLE);
    DWORD owner = 0;
    if (!dialog || !IsWindowVisible(dialog)) continue;
    GetWindowThreadProcessId(dialog, &owner);
    if (owner != GetCurrentProcessId()) continue;
    int choice = matches(GAME "answer.txt", "yes") ? IDOK :
                 matches(GAME "answer.txt", "cancel") ? IDCANCEL : 0;
    if (choice && DeleteFileA(GAME "answer.txt") &&
        PostMessageA(dialog, WM_COMMAND, choice, (LPARAM)GetDlgItem(dialog, choice))) {
      return 0;
    }
  }
  ExitProcess(9);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE prior, LPSTR args, int show) {
  (void)instance;
  (void)prior;
  (void)show;
  if (!GetProcAddress(GetModuleHandleA("ntdll.dll"), "wine_get_version") ||
      !matches(GAME "game.exe", "vnvault-test-only") ||
      !matches(GAME "Data\\story.txt", "before") ||
      getenv("VNV_TEST_CALLER") ||
      GetFileAttributesA(GAME "Saves") != INVALID_FILE_ATTRIBUTES ||
      GetFileAttributesA(GAME "userdata") != INVALID_FILE_ATTRIBUTES ||
      GetFileAttributesA(GAME "slot.sav") != INVALID_FILE_ATTRIBUTES ||
      GetFileAttributesA(GAME ".private") != INVALID_FILE_ATTRIBUTES) return 2;

  if (!strncmp(args, "--writer ", 9)) {
    HANDLE parent = (HANDLE)(uintptr_t)strtoull(args + 9, NULL, 10);
    if (WaitForSingleObject(parent, 30000) != WAIT_OBJECT_0) return 3;
    // Exporting as soon as the parent exits would miss both writes.
    Sleep(500);
    return write_text(GAME "Data\\story.txt", "approved") &&
           write_text(GAME "Data\\child.txt", "after-parent-exit") ? 0 : 4;
  }

  HANDLE thread = CreateThread(NULL, 0, answer, NULL, 0, NULL);
  if (!thread) return 5;
  CloseHandle(thread);
  if (MessageBoxA(NULL, "Apply the synthetic text change?", TITLE,
                  MB_OKCANCEL | MB_DEFBUTTON2) != IDOK) return 6;

  HANDLE self = GetCurrentProcess(), parent;
  char exe[MAX_PATH], command[64];
  if (!DuplicateHandle(self, self, self, &parent, SYNCHRONIZE, TRUE, 0) ||
      !GetModuleFileNameA(NULL, exe, sizeof exe)) return 7;
  snprintf(command, sizeof command, "fixture.exe --writer %llu",
           (unsigned long long)(uintptr_t)parent);
  STARTUPINFOA start = { .cb = sizeof start };
  PROCESS_INFORMATION child;
  if (!CreateProcessA(exe, command, NULL, NULL, TRUE, 0, NULL, NULL,
                      &start, &child)) return 8;
  CloseHandle(child.hThread);
  CloseHandle(child.hProcess);
  CloseHandle(parent);
  return 0;
}
