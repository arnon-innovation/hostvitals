import { ApiError, AuthError, ConnectionError, MagnifierClient, TimeoutError } from "magnifier-sdk";

const server = new MagnifierClient({
  url: "https://web-1.example.com:9443",
  token: process.env.MAGNIFIER_TOKEN,
});

try {
  const info = await server.info();
  console.log(`${info.hostname} runs ${info.os}`);
} catch (error) {
  if (error instanceof AuthError) console.error("Check the token.");
  else if (error instanceof ConnectionError) console.error("Is the agent running?", error.message);
  else if (error instanceof TimeoutError) console.error("The server is too slow to answer.");
  else if (error instanceof ApiError) console.error(error.status, error.code);
  else throw error;
}
