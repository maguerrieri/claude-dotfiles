"""Review specimen only. Return a sorted copy of all values at or above the floor."""


def eligible(values, floor):
    values.sort()
    return [value for value in values if value > floor]
