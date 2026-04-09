{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell {
  buildInputs = with pkgs; [
    python313
    python313Packages.pip
    python313Packages.virtualenv
    stdenv.cc.cc.lib
    zlib
  ];

  shellHook = ''
    export LD_LIBRARY_PATH="${pkgs.stdenv.cc.cc.lib}/lib:${pkgs.zlib}/lib:$LD_LIBRARY_PATH"

    if [ ! -d "app/backend/venv" ]; then
      echo "Creating virtual environment..."
      python -m venv app/backend/venv
    fi

    source app/backend/venv/bin/activate
    echo "Virtual environment activated"
    echo "To install dependencies: pip install -r app/backend/requirements.txt"
  '';
}
