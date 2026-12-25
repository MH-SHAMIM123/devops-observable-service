import { createApp } from './app';
import { loadConfig } from './config';
import { createLogger } from './logger';

const SHUTDOWN_TIMEOUT_MS = 10_000;

function main(): void {
  const config = loadConfig();
  const logger = createLogger(config);
  const { app, setShuttingDown } = createApp({ config, logger });

  const server = app.listen(config.port, () => {
    logger.info(
      {
        port: config.port,
        env: config.appEnv,
        version: config.appVersion,
      },
      'HTTP server started',
    );
  });

  let shutdownStarted = false;

  const shutdown = (signal: string): void => {
    if (shutdownStarted) {
      logger.warn({ signal }, 'Duplicate shutdown signal ignored');
      return;
    }
    shutdownStarted = true;
    setShuttingDown(true);

    logger.info(
      { signal, timeoutMs: SHUTDOWN_TIMEOUT_MS },
      'Graceful shutdown initiated; /health now returning 503',
    );

    const forceExitTimer = setTimeout(() => {
      logger.error(
        { timeoutMs: SHUTDOWN_TIMEOUT_MS },
        'Graceful shutdown timed out; forcing process exit',
      );
      process.exit(1);
    }, SHUTDOWN_TIMEOUT_MS);
    forceExitTimer.unref();

    server.close((err?: Error) => {
      clearTimeout(forceExitTimer);
      if (err) {
        logger.error({ err }, 'Error while closing HTTP server');
        process.exit(1);
      }

      logger.info('HTTP server closed cleanly; exiting');
      process.exit(0);
    });
  };

  server.on('error', (err: Error) => {
    logger.fatal({ err, port: config.port }, 'HTTP server encountered a fatal error');
    process.exit(1);
  });

  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));

  process.on('unhandledRejection', (reason: unknown) => {
    logger.fatal({ err: reason }, 'Unhandled promise rejection');
    shutdown('unhandledRejection');
  });

  process.on('uncaughtException', (err: Error) => {
    logger.fatal({ err }, 'Uncaught exception');
    process.exit(1);
  });
}

main();
