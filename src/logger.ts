import pino, { type Logger } from 'pino';
import type { AppConfig } from './config';

export type AppLogger = Logger;

export function createLogger(config: AppConfig): AppLogger {
  return pino({
    level: config.logLevel,
    base: {
      service: 'devops-observable-service',
      env: config.appEnv,
      version: config.appVersion,
    },
    timestamp: pino.stdTimeFunctions.isoTime,
    formatters: {
      level: (label: string) => ({ level: label }),
    },
  });
}
