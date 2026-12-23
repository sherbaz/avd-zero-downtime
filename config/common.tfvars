# Shared by every environment. A value in config/<environment>.tfvars wins over the same value here.

location = "australiaeast"
prefix   = "avd"

tags = {}

# The gallery that stores patched images. Set subscription_id when it is not in the environment's own subscription.
gallery = {
  subscription_id = ""
  resource_group  = "rg-avd-images"
  name            = "galavd"
  definition      = "win11-avd"
}
