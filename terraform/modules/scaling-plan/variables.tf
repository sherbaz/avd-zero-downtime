variable "name" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "host_pool_id" {
  type = string
}

variable "exclusion_tag" {
  description = "Autoscale leaves hosts with this tag alone. The rollout sets it on hosts that are being checked or drained."
  type        = string
}

variable "schedule" {
  type = object({
    time_zone              = string
    ramp_up_start          = string
    peak_start             = string
    ramp_down_start        = string
    off_peak_start         = string
    minimum_hosts_percent  = number
    capacity_threshold     = number
    ramp_down_threshold    = number
    ramp_down_wait_minutes = number
  })
}
