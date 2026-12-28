export function requireOptionValue(argv, index, optionName, { allowEmpty = false } = {}) {
  const value = argv[index + 1];
  if (value === undefined || value.startsWith("-") || (!allowEmpty && value === "")) {
    throw new Error(`Missing value for option ${optionName}`);
  }
  return value;
}
