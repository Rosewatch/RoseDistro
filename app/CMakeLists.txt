cmake_minimum_required(VERSION 3.14)
project(rosewatch VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)

# Build type
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()

# Compiler flags
set(CMAKE_C_FLAGS_RELEASE "-O2 -DNDEBUG")
set(CMAKE_CXX_FLAGS_RELEASE "-O2 -DNDEBUG")

# Platform detection
if(DEFINED PLATFORM)
    message(STATUS "Platform specified: ${PLATFORM}")
else()
    # Default to DRM for Raspberry Pi
    set(PLATFORM "DRM")
    message(STATUS "Platform defaulting to: ${PLATFORM}")
endif()

# OpenGL version
if(DEFINED OPENGL_VERSION)
    message(STATUS "OpenGL version specified: ${OPENGL_VERSION}")
else()
    set(OPENGL_VERSION "ES2")
    message(STATUS "OpenGL version defaulting to: ${OPENGL_VERSION}")
endif()

# Find required packages
find_package(PkgConfig REQUIRED)

# Try to find raylib
find_package(raylib QUIET)
if(NOT raylib_FOUND)
    # Raylib not found via CMake, try pkg-config
    pkg_check_modules(RAYLIB raylib)
    if(RAYLIB_FOUND)
        message(STATUS "Found raylib via pkg-config")
        set(RAYLIB_INCLUDE_DIRS ${RAYLIB_INCLUDE_DIRS})
        set(RAYLIB_LIBRARIES ${RAYLIB_LIBRARIES})
    else()
        # Fetch raylib from source
        message(STATUS "Fetching raylib from source...")
        include(FetchContent)
        FetchContent_Declare(
            raylib
            GIT_REPOSITORY https://github.com/raysan5/raylib.git
            GIT_TAG 5.0
            GIT_SHALLOW TRUE
        )

        # Configure raylib build options for DRM platform
        set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
        set(BUILD_GAMES OFF CACHE BOOL "" FORCE)
        set(PLATFORM ${PLATFORM} CACHE STRING "" FORCE)
        set(OPENGL_VERSION ${OPENGL_VERSION} CACHE STRING "" FORCE)

        FetchContent_MakeAvailable(raylib)
    endif()
endif()

# Find DRM/GBM libraries for DRM platform
if(PLATFORM STREQUAL "DRM")
    pkg_check_modules(DRM REQUIRED libdrm)
    pkg_check_modules(GBM REQUIRED gbm)
    pkg_check_modules(EGL REQUIRED egl)
    pkg_check_modules(GLES REQUIRED glesv2)

    message(STATUS "DRM libraries found:")
    message(STATUS "  DRM: ${DRM_LIBRARIES}")
    message(STATUS "  GBM: ${GBM_LIBRARIES}")
    message(STATUS "  EGL: ${EGL_LIBRARIES}")
    message(STATUS "  GLESv2: ${GLES_LIBRARIES}")
endif()

# Main executable
add_executable(rosewatch main.cpp)

# Include directories
target_include_directories(rosewatch PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
)

if(RAYLIB_INCLUDE_DIRS)
    target_include_directories(rosewatch PRIVATE ${RAYLIB_INCLUDE_DIRS})
endif()

if(PLATFORM STREQUAL "DRM")
    target_include_directories(rosewatch PRIVATE
        ${DRM_INCLUDE_DIRS}
        ${GBM_INCLUDE_DIRS}
        ${EGL_INCLUDE_DIRS}
        ${GLES_INCLUDE_DIRS}
    )
endif()

# Link libraries
if(raylib_FOUND OR TARGET raylib)
    target_link_libraries(rosewatch PRIVATE raylib)
elseif(RAYLIB_LIBRARIES)
    target_link_libraries(rosewatch PRIVATE ${RAYLIB_LIBRARIES})
endif()

if(PLATFORM STREQUAL "DRM")
    target_link_libraries(rosewatch PRIVATE
        ${DRM_LIBRARIES}
        ${GBM_LIBRARIES}
        ${EGL_LIBRARIES}
        ${GLES_LIBRARIES}
    )
endif()

# Additional system libraries
target_link_libraries(rosewatch PRIVATE
    m       # Math library
    pthread # Threading
    dl      # Dynamic loading
)

# Compile definitions
target_compile_definitions(rosewatch PRIVATE
    PLATFORM_DRM
    GRAPHICS_API_OPENGL_ES2
)

# Install
install(TARGETS rosewatch
    RUNTIME DESTINATION bin
)

# Print configuration summary
message(STATUS "")
message(STATUS "RoseWatch Configuration:")
message(STATUS "  Platform: ${PLATFORM}")
message(STATUS "  OpenGL: ${OPENGL_VERSION}")
message(STATUS "  Build type: ${CMAKE_BUILD_TYPE}")
message(STATUS "")
