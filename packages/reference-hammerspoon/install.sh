# anfs/reference-hammerspoon: the Spoons 20-reference.lua uses (AClock, BingDaily)
# https://www.hammerspoon.org/go/#helloworld

post_install() {
  local spoon_dir=$HOME/.hammerspoon/Spoons spoon
  mkdir -p $spoon_dir

  local spoons=("AClock" "BingDaily")
  for spoon in "${spoons[@]}"; do
    if [[ ! -d "$spoon_dir/$spoon.spoon" ]]; then
      user_message "Installing spoon: $spoon"
      curl -L https://github.com/Hammerspoon/Spoons/raw/master/Spoons/$spoon.spoon.zip -o /tmp/$spoon.spoon.zip
      unzip -q /tmp/$spoon.spoon.zip -d $spoon_dir
      rm /tmp/$spoon.spoon.zip
    else
      user_message "Spoon already installed: $spoon"
    fi
  done
}
