#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <span>
#include <string>
#include <vector>

#include "filesystem/xex_image.h"

namespace {

std::vector<rex::u8> ReadFile(const std::filesystem::path& path) {
  std::ifstream in(path, std::ios::binary | std::ios::ate);
  if (!in) {
    return {};
  }
  const std::streamsize size = in.tellg();
  if (size <= 0) {
    return {};
  }
  std::vector<rex::u8> data(static_cast<size_t>(size));
  in.seekg(0);
  if (!in.read(reinterpret_cast<char*>(data.data()), size)) {
    return {};
  }
  return data;
}

bool WriteFile(const std::filesystem::path& path, std::span<const rex::u8> data) {
  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  if (!out) {
    return false;
  }
  out.write(reinterpret_cast<const char*>(data.data()),
            static_cast<std::streamsize>(data.size()));
  return out.good();
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 3) {
    std::cerr << "usage: ds_xex_probe <default.xex> <decoded-image.bin>\n";
    return 2;
  }

  const std::filesystem::path source = argv[1];
  const std::filesystem::path output = argv[2];
  const std::vector<rex::u8> file = ReadFile(source);
  if (file.empty()) {
    std::cerr << "failed to read " << source << "\n";
    return 1;
  }

  auto parsed = rex::filesystem::XEXImage::Parse(file);
  if (!parsed) {
    std::cerr << "XEX parse failed: " << parsed.error().GetDescription() << "\n";
    return 1;
  }

  auto image = std::move(*parsed);
  const rex::u32 image_size = image.GetImageSize();
  std::vector<rex::u8> decoded(image_size);
  if (auto result = image.Decode(file, decoded); !result) {
    std::cerr << "XEX decode failed: " << result.error().GetDescription() << "\n";
    return 1;
  }

  if (!WriteFile(output, decoded)) {
    std::cerr << "failed to write " << output << "\n";
    return 1;
  }

  auto pe = rex::filesystem::ParsePE(decoded);
  if (!pe) {
    std::cerr << "PE parse failed: " << pe.error().GetDescription() << "\n";
    return 1;
  }

  std::cout << "load_address=0x" << std::hex
            << image.GetSecurity().load_address << " image_size=0x"
            << image_size << "\n";
  for (const auto& section : pe->sections) {
    std::cout << section.name << " address=0x" << section.address
              << " virtual_size=0x" << section.size
              << " raw_size=0x" << section.raw_size << "\n";
  }
  return 0;
}
