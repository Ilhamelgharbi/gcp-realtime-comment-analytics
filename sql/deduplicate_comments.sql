MERGE `<PROJECT_ID>.youtube_comments.comments_dedup` T
USING (
  SELECT comment_id, comment_text, published_at,
         ROW_NUMBER() OVER (PARTITION BY comment_id ORDER BY published_at ASC) AS rn
  FROM `<PROJECT_ID>.youtube_comments.comments`
) S
ON T.comment_id = S.comment_id
WHEN NOT MATCHED AND S.rn = 1 THEN
  INSERT (comment_id, comment_text, published_at)
  VALUES (S.comment_id, S.comment_text, S.published_at);
