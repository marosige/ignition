## Fish

![My fish shell](./fish.png)  

#### About
I use the Fish shell for its suggestions, smart tab completions and syntax highlighting, but I use bash for scripting.  

#### How I use it
* I write my scripts in bash and use the `#!/usr/bin/env bash` shebang line in my scripts. (This picks up the newer bash (5.2 instead of the system 3.2) installed from Homebrew.)
* I only use fish’s scripting language to configure fish in `config.fish`  
* Instead of using fish functions I write bash scripts and add my `bin` folder to the `PATH`
* Instead of adding things the fish way, I put every persistent change in the `config.fish` file (like adding to the PATH).

#### Acknowledgments

- [OneDark theme](https://github.com/rkbk60/onedark-fish/tree/master) - I use the One Dark theme everywhere it is possible.
