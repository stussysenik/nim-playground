## Build config for lazyvim_trainer
## Native: nim c -d:release -p:~/.nimble/pkgs2/naylib-26.08.0-19dd4e7e34c705c677e89b3a6516846c9f2e0125 lazyvim_trainer.nim
## Web:    nim c -d:release -d:emscripten -p:~/.nimble/pkgs2/naylib-26.08.0-19dd4e7e34c705c677e89b3a6516846c9f2e0125 lazyvim_trainer.nim

when defined(emscripten):
  --define:GraphicsApiOpenGlEs2
  --os:linux
  --cpu:wasm32
  --cc:clang
  when buildOS == "windows":
    --clang.exe:emcc.bat
    --clang.linkerexe:emcc.bat
    --clang.cpp.exe:emcc.bat
    --clang.cpp.linkerexe:emcc.bat
  else:
    --clang.exe:emcc
    --clang.linkerexe:emcc
    --clang.cpp.exe:emcc
    --clang.cpp.linkerexe:emcc
  --threads:on
  --panics:on
  --define:noSignalHandler
  --passL:"-o build/index.html"
  --passL:"--shell-file minshell.html"
