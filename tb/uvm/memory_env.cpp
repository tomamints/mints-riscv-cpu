// Minimal DPI bridge for the production RAM/ROM image loader. The UVM
// harness has no terminal input or separate C++ simulation loop.
#include <cstdlib>

extern "C" const char* get_env_value(const char* key)
{
    const char* value = std::getenv(key);
    return value == nullptr ? "" : value;
}
