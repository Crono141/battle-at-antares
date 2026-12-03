extends RefCounted
## Battle to Orion's entry in the pastimes (WP6.12): the host (res://pastimes/pastimes.gd) reads
## LIST from every enabled package's pastimes.gd. "script" and "card" are relative to this folder.
## "id" names the high-score table too (res://pastimes/scores.gd), so it stays "shmup".

const LIST := [
	{
		"id": "shmup",
		"name": "Battle to Orion",
		"card": "", # none yet: the card shows the name
		"script": "shmup.gd",
		"credit": "A vertical shooter with your empire's ships",
		"detail": ["waves", "WAVES"], # the high-score table's last column: entry key, heading
	},
]
