// Minimal Android process-memory reader for bounded, read-only diagnostics.
#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum {
  kExitUsage = 2,
  kExitOpen = 3,
  kExitRead = 4,
  kExitWrite = 5,
  kMaxRead = 16 * 1024 * 1024,
};

static int ParsePid(const char* text, int* out) {
  char* end = NULL;
  long value = strtol(text, &end, 10);
  if (!text[0] || *end || value <= 0 || value > 0x7fffffff) {
    return 0;
  }
  *out = (int)value;
  return 1;
}

static int ParseHex(const char* text, uint64_t* out) {
  char* end = NULL;
  unsigned long long value = strtoull(text, &end, 16);
  if (!text[0] || *end) {
    return 0;
  }
  *out = (uint64_t)value;
  return 1;
}

static int WriteAll(const uint8_t* data, size_t size) {
  while (size) {
    ssize_t written = write(STDOUT_FILENO, data, size);
    if (written < 0) {
      if (errno == EINTR) {
        continue;
      }
      return 0;
    }
    data += written;
    size -= (size_t)written;
  }
  return 1;
}

int main(int argc, char** argv) {
  if (argc != 4) {
    fprintf(stderr, "usage: %s PID HEX_ADDRESS LENGTH\n", argv[0]);
    return kExitUsage;
  }

  int pid = 0;
  uint64_t address = 0;
  char* length_end = NULL;
  unsigned long length = strtoul(argv[3], &length_end, 10);
  if (!ParsePid(argv[1], &pid) || !ParseHex(argv[2], &address) ||
      !argv[3][0] || *length_end || length == 0 || length > kMaxRead ||
      address > UINT64_MAX - length) {
    fprintf(stderr, "invalid PID, address or length\n");
    return kExitUsage;
  }

  char path[64];
  snprintf(path, sizeof(path), "/proc/%d/mem", pid);
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    fprintf(stderr, "open %s: %s\n", path, strerror(errno));
    return kExitOpen;
  }

  uint8_t buffer[16384];
  uint64_t offset = address;
  size_t remaining = (size_t)length;
  while (remaining) {
    size_t chunk = remaining < sizeof(buffer) ? remaining : sizeof(buffer);
    ssize_t count = pread(fd, buffer, chunk, (off_t)offset);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      fprintf(stderr, "pread at 0x%llx: %s\n",
              (unsigned long long)offset, strerror(errno));
      close(fd);
      return kExitRead;
    }
    if (count == 0) {
      fprintf(stderr, "short read at 0x%llx\n",
              (unsigned long long)offset);
      close(fd);
      return kExitRead;
    }
    if (!WriteAll(buffer, (size_t)count)) {
      fprintf(stderr, "stdout write: %s\n", strerror(errno));
      close(fd);
      return kExitWrite;
    }
    offset += (uint64_t)count;
    remaining -= (size_t)count;
  }

  close(fd);
  return 0;
}
