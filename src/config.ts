export type LogLevel = 'fatal' | 'error' | 'warn' | 'info' | 'debug' | 'trace' | 'silent';

export interface AppConfig {
  port: number;
  logLevel: LogLevel;
  appEnv: string;
  appVersion: string;
}

const VALID_LOG_LEVELS = new Set<LogLevel>([
  'fatal',
  'error',
  'warn',
  'info',
  'debug',
  'trace',
  'silent',
]);

function parsePort(rawPort: string | undefined): number {
  if (rawPort === undefined || rawPort.trim() === '') {
    return 8080;
  }

  const trimmed = rawPort.trim();
  if (!/^\d+$/.test(trimmed)) {
    throw new Error(`Invalid PORT "${rawPort}": must be an integer between 1 and 65535`);
  }

  const port = Number(trimmed);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(`Invalid PORT "${rawPort}": must be an integer between 1 and 65535`);
  }

  return port;
}

function parseLogLevel(rawLevel: string | undefined): LogLevel {
  if (rawLevel === undefined || rawLevel.trim() === '') {
    return 'info';
  }

  const normalized = rawLevel.trim().toLowerCase() as LogLevel;
  if (!VALID_LOG_LEVELS.has(normalized)) {
    throw new Error(
      `Invalid LOG_LEVEL "${rawLevel}": expected one of ${Array.from(VALID_LOG_LEVELS).join(', ')}`,
    );
  }

  return normalized;
}

function parseNonEmptyString(
  rawValue: string | undefined,
  defaultValue: string,
  name: string,
): string {
  if (rawValue === undefined || rawValue.trim() === '') {
    return defaultValue;
  }

  const trimmed = rawValue.trim();
  if (trimmed.length > 64 || !/^[a-zA-Z0-9._-]+$/.test(trimmed)) {
    throw new Error(
      `Invalid ${name} "${rawValue}": must be 1-64 characters matching [a-zA-Z0-9._-]`,
    );
  }

  return trimmed;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  return {
    port: parsePort(env.PORT),
    logLevel: parseLogLevel(env.LOG_LEVEL),
    appEnv: parseNonEmptyString(env.APP_ENV, 'development', 'APP_ENV'),
    appVersion: parseNonEmptyString(env.APP_VERSION, '1.0.0', 'APP_VERSION'),
  };
}
