#pragma once

#include <string_view>

bool HostMovieBackendEnabled();
bool HostMovieStart(std::string_view movie_name);
bool HostMovieStartAsync(std::string_view movie_name);
int HostMoviePollState();

void* HostMovieJniEnv();
void* HostMovieLoadClass(const char* name);
