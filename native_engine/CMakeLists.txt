cmake_minimum_required(VERSION 3.16)
project(enrutador_puno LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(ENRUTADOR_BUILD_CLI "Construir ejecutables CLI y benchmark" ON)
option(ENRUTADOR_BUILD_TESTS "Construir suite unit_tests C++20" ON)
option(ENRUTADOR_BUILD_SERVER "Construir servidor C++ opcional (Fase 4)" OFF)

add_library(routing_core STATIC
    third_party/simdjson/simdjson.cpp
    core/src/graph_csr.cpp
    core/src/spatial_rtree.cpp
    core/src/prv2_io.cpp
    core/src/cadastre_pipeline.cpp
    core/src/search_index.cpp
    core/src/astar_bidirectional.cpp
    core/src/tsp_solver.cpp
    core/src/knapsack_solver.cpp
    core/src/mst_solver.cpp
    core/src/bellman_ford_energy.cpp
    core/src/municipal_analytics.cpp
    core/src/cch_accelerator.cpp
    core/src/routing_engine.cpp
)
set_target_properties(routing_core PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_include_directories(routing_core PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/core/include
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/simdjson
)
target_compile_features(routing_core PUBLIC cxx_std_20)

if(MSVC)
    target_compile_options(routing_core PRIVATE $<$<NOT:$<CONFIG:Debug>>:/O2> /EHsc /W3 /utf-8 /D_CRT_SECURE_NO_WARNINGS)
else()
    target_compile_options(routing_core PRIVATE -O3 -Wall)
endif()

add_library(enrutador_puno SHARED
    adapters/ffi/ffi_bridge.cpp
)
target_include_directories(enrutador_puno PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/include
)
target_link_libraries(enrutador_puno PRIVATE routing_core)
target_compile_features(enrutador_puno PRIVATE cxx_std_20)

if(MSVC)
    target_compile_options(enrutador_puno PRIVATE $<$<NOT:$<CONFIG:Debug>>:/O2> /EHsc /W3 /utf-8)
else()
    target_compile_options(enrutador_puno PRIVATE -O3 -Wall)
endif()

if(WIN32)
    set_target_properties(enrutador_puno PROPERTIES PREFIX "")
endif()

if(ANDROID)
    # Paginas de 16 KB (requisito Google Play Android 15+)
    target_link_options(enrutador_puno PRIVATE "-Wl,-z,max-page-size=16384")
elseif(ENRUTADOR_BUILD_CLI)
    add_executable(main_cli
        src/main_cli.cpp
    )
    target_include_directories(main_cli PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
    target_link_libraries(main_cli PRIVATE routing_core)
    target_compile_features(main_cli PRIVATE cxx_std_20)
    if(MSVC)
        target_compile_options(main_cli PRIVATE $<$<NOT:$<CONFIG:Debug>>:/O2> /EHsc /W3 /utf-8)
    else()
        target_compile_options(main_cli PRIVATE -O3 -Wall)
    endif()

    add_executable(benchmark
        tests/benchmark.cpp
    )
    target_include_directories(benchmark PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
    target_link_libraries(benchmark PRIVATE routing_core)
    target_compile_features(benchmark PRIVATE cxx_std_20)
    if(MSVC)
        target_compile_options(benchmark PRIVATE $<$<NOT:$<CONFIG:Debug>>:/O2> /EHsc /W3 /utf-8)
    else()
        target_compile_options(benchmark PRIVATE -O3 -Wall)
    endif()

    if(ENRUTADOR_BUILD_TESTS)
        add_executable(unit_tests
            tests/unit_tests.cpp
        )
        target_include_directories(unit_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
        target_link_libraries(unit_tests PRIVATE routing_core)
        target_compile_features(unit_tests PRIVATE cxx_std_20)
        if(MSVC)
            target_compile_options(unit_tests PRIVATE $<$<NOT:$<CONFIG:Debug>>:/O2> /EHsc /W3 /utf-8)
        else()
            target_compile_options(unit_tests PRIVATE -O3 -Wall)
        endif()
    endif()

    if(ENRUTADOR_BUILD_SERVER)
        add_executable(enrutador_server
            server/http_server.cpp
        )
        target_include_directories(enrutador_server PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
        target_link_libraries(enrutador_server PRIVATE routing_core)
        if(WIN32)
            target_link_libraries(enrutador_server PRIVATE ws2_32)
        endif()
        target_compile_features(enrutador_server PRIVATE cxx_std_20)
        if(MSVC)
            target_compile_options(enrutador_server PRIVATE $<$<NOT:$<CONFIG:Debug>>:/O2> /EHsc /W3 /utf-8)
        else()
            target_compile_options(enrutador_server PRIVATE -O3 -Wall)
        endif()
    endif()
endif()
