import { existsSync } from 'node:fs';
import { createApp } from './app.js';

if (existsSync('.env')) process.loadEnvFile('.env');
const port = Number(process.env.PORT ?? 3000);
createApp(process.env).listen(port, () => console.log(`Who Live server: http://localhost:${port}`));
